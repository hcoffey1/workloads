#!/bin/bash
# bwa-mem2: index GRCh38 chr1-3, then align human HG002 reads. BM2_PAIRS overrides the read pairs.
source "$CUR_PATH/scripts/genomics_common.sh"

config_bwa_mem2() {
    genomics_size "$2" 2000000
    PAIRS="${BM2_PAIRS:-$SIZE}"
}

build_bwa_mem2() {
    genomics_build bwa_mem2 "$GEN/bwa-mem2/bwa-mem2"
    genomics_build samtools "$SAMTOOLS"
    genomics_pairs hg002 "$PAIRS"
    BM2_REF="$GDATA/grch38.chr1_chr2_chr3.fa"    # the full index takes 55 min and 69 GB
    if [[ ! -s "$BM2_REF" ]]; then
        genomics_ref GRCh38
        "$SAMTOOLS" faidx "$OUT" chr1 chr2 chr3 > "$BM2_REF.$$.tmp"
        mv "$BM2_REF.$$.tmp" "$BM2_REF"
    fi
}

run_bwa_mem2() {
    genomics_prepare_run "$1"
    genomics_launch_steps "cp $BM2_REF ref.fa
$GEN/bwa-mem2/bwa-mem2 index ref.fa
$GEN/bwa-mem2/bwa-mem2 mem -t $GT ref.fa $R1 $R2 > aln.sam"
}

clean_bwa_mem2() { stop_bwmon; }
