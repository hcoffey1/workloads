#!/bin/bash
# Shared by the genomics suites (scripts/workloads/{spades,megahit,velvet,...}.sh): sizes, inputs and launch.
# The workload name is the run length: `run.sh -b spades -w 15m` or `-w 1h`. Sizes were calibrated at 32 threads with
# 32 vCPUs and no tier limits, so runs under run.sh's default placement (one node's CPUs, slow-tier memory) take longer.
# Inputs are downloaded and cut down on first use (up to ~100 GB in total).
#   GENOMICS_DATA     input directory (default genomics/data)
#   GENOMICS_THREADS  threads (default 32; Jellyfish and KMC have their own, see their scripts)
source "$CUR_PATH/scripts/workload_utils.sh"

GEN="$CUR_PATH/genomics"
GDATA="${GENOMICS_DATA:-$GEN/data}"
GT="${GENOMICS_THREADS:-32}"
JAVA17=/usr/lib/jvm/java-17-openjdk-amd64
SAMTOOLS="$GEN/samtools/samtools"

# genomics_size <workload> <15m value> [1h value] -> SIZE
genomics_size() {
    case "$1" in
        15m) SIZE="$2" ;;
        1h)  [[ -n "${3:-}" ]] || { echo "ERROR: $SUITE has no calibrated 1h size (only 15m)" >&2; return 1; }
             SIZE="$3" ;;
        *)   echo "ERROR: unknown workload '$1' for $SUITE (expected 15m or 1h)" >&2; return 1 ;;
    esac
}

# genomics_build <setup.sh job> <binary>: build the tool if it is missing
genomics_build() { [[ -x "$2" ]] || "$CUR_PATH/setup.sh" "$1"; mkdir -p "$GDATA"; }

# ---- inputs: each function leaves the file's path in OUT ----
genomics_get() {    # <url> <file>
    [[ -s "$2" ]] && return 0
    echo "Downloading $(basename "$2")"
    curl -sSfL --retry 5 -C - -o "$2.part" "$1"
    mv "$2.part" "$2"
}

genomics_ref() {    # GRCh38 | TAIR10
    local ncbi=https://ftp.ncbi.nlm.nih.gov/genomes/all url
    case "$1" in
        GRCh38) url=$ncbi/GCA/000/001/405/GCA_000001405.15_GRCh38/seqs_for_alignment_pipelines.ucsc_ids/GCA_000001405.15_GRCh38_no_alt_analysis_set.fna.gz ;;
        TAIR10) url=$ncbi/GCF/000/001/735/GCF_000001735.4_TAIR10.1/GCF_000001735.4_TAIR10.1_genomic.fna.gz ;;
    esac
    OUT="$GDATA/$1.fa"
    [[ -s "$OUT" ]] && return 0
    genomics_get "$url" "$OUT.gz"
    gzip -cd "$OUT.gz" > "$OUT.$$.tmp"
    mv "$OUT.$$.tmp" "$OUT"
}

genomics_sra() {    # <accession> [1|2]: reads as FASTQ
    OUT="$GDATA/$1${2:+_$2}.fastq"
    [[ -s "$OUT" ]] && return 0
    local kit="$GDATA/sratoolkit"
    if [[ ! -d "$kit" ]]; then
        genomics_get https://ftp-trace.ncbi.nlm.nih.gov/sra/sdk/current/sratoolkit.current-ubuntu64.tar.gz "$kit.tar.gz"
        mkdir -p "$kit.$$.tmp"
        tar -C "$kit.$$.tmp" --strip-components=1 -xzf "$kit.tar.gz"
        mv "$kit.$$.tmp" "$kit"
    fi
    genomics_get "https://sra-pub-run-odp.s3.amazonaws.com/sra/$1/$1" "$GDATA/$1.sra"
    "$kit/bin/fasterq-dump" -e 8 -t "$GDATA/tmp_$1" -O "$GDATA" "$GDATA/$1.sra"
}

genomics_hg002() {    # <1|2>: human HG002 Illumina 2x250, lane 1
    OUT="$GDATA/HG002_R$1.fastq.gz"
    genomics_get "https://ftp-trace.ncbi.nlm.nih.gov/ReferenceSamples/giab/data/AshkenazimTrio/HG002_NA24385_son/NIST_Illumina_2x250bps/reads/D1_S1_L001_R$1_001.fastq.gz" "$OUT"
}

genomics_first() {    # <reads>: the first N reads of $OUT
    local src="$OUT" name
    name=$(basename "${src%.gz}" .fastq)
    OUT="$GDATA/$name.$1.fastq"
    [[ -s "$OUT" ]] && return 0
    head -n $(($1 * 4)) < <(gzip -cdf "$src") > "$OUT.$$.tmp"
    [[ -s "$OUT.$$.tmp" ]]
    mv "$OUT.$$.tmp" "$OUT"
}

# genomics_pairs <sra accession | hg002> <read pairs> -> R1, R2
genomics_pairs() {
    local m
    for m in 1 2; do
        if [[ "$1" == hg002 ]]; then genomics_hg002 $m; else genomics_sra "$1" $m; fi
        genomics_first "$2"
        printf -v "R$m" %s "$OUT"
    done
}

genomics_length() {    # <CHR:START-END[,...]>: total bases
    local r t=0
    for r in ${1//,/ }; do r=${r#*:}; t=$((t + ${r#*-} - ${r%-*} + 1)); done
    echo $t
}

# genomics_region <ont|hifi> <CHR:START-END[,...]>: A. thaliana reads from those regions, each at 40x. Reads from one
# region at normal depth, because a few reads of the whole genome put Canu into a very slow low-coverage mode.
genomics_region() {
    local kind="$1" regions="$2" bam="$GDATA/$1_tair10.bam" acc=ERR11436632 r
    [[ "$kind" == hifi ]] && acc=ERR11437314
    local out="$GDATA/$kind.$(echo "$regions" | tr ':,-' '_+_').40x.fastq"
    if [[ ! -s "$out" ]]; then
        [[ -x "$SAMTOOLS" ]] || "$CUR_PATH/setup.sh" samtools
        if [[ ! -s "$bam.bai" ]]; then
            [[ -x "$CUR_PATH/minimap2/minimap2" ]] || make -C "$CUR_PATH/minimap2" -j"$(nproc)"
            genomics_ref TAIR10; local ref="$OUT"
            genomics_sra $acc
            "$CUR_PATH/minimap2/minimap2" -ax "map-$kind" -t "$(nproc)" "$ref" "$OUT" | "$SAMTOOLS" sort -@ 8 -o "$bam" -
            "$SAMTOOLS" index "$bam"
        fi
        for r in ${regions//,/ }; do
            awk -v m=$(($(genomics_length "$r") * 40)) 'NR%4==1 && b>=m {exit} {print} NR%4==2 {b+=length($0)}' \
                < <("$SAMTOOLS" view -b -F 0x904 "$bam" "$r" | "$SAMTOOLS" fastq - 2>/dev/null)
        done > "$out.$$.tmp"
        [[ -s "$out.$$.tmp" ]]
        mv "$out.$$.tmp" "$out"
    fi
    OUT="$out"
}

# ---- launch ----
# genomics_prepare_run <workload>: output names, and an empty directory for the tool's own files -> GWORK
genomics_prepare_run() {
    generate_workload_filenames "$1"
    GWORK="$OUTPUT_DIR/${SUITE}_$1_iter${CURRENT_ITERATION}_work"
    run_sudo rm -rf "$GWORK"    # the tools refuse an existing output directory; its files belong to root
    mkdir -p "$GWORK"
}

# genomics_launch <binary> <args> [env lines]
genomics_launch() {
    # shortcut: create_workload_wrapper limits a tiering library to the launched binary's name, but most of these tools
    # do their work in child programs; set REGENT_TARGET_EXE (e.g. spades-core, velvetg) for tiering runs.
    if [[ -n "${HEMEMPOL:-}" && -z "${REGENT_TARGET_EXE:-}" ]]; then
        echo "WARNING: tiering only $(basename "$1"); set REGENT_TARGET_EXE if $SUITE works in a child program" >&2
    fi
    create_workload_wrapper "$WRAPPER" "$PIDFILE" "$1" "$2" "${3:-}" "$GWORK"
    run_workload_standard
    start_bwmon
}

# genomics_launch_steps <shell commands> [env lines]: several programs in sequence
genomics_launch_steps() {
    printf 'set -e\n%s\n' "$1" > "$GWORK/steps.sh"
    genomics_launch /bin/bash steps.sh "${2:-}"
}
