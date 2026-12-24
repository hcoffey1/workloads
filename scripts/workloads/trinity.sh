#!/bin/bash
# Trinity transcript assembly, A. thaliana RNA reads. TRINITY_PAIRS overrides the read pairs (one small job per read cluster).
source "$CUR_PATH/scripts/genomics_common.sh"

config_trinity() {
    genomics_size "$2" 100000
    PAIRS="${TRINITY_PAIRS:-$SIZE}"
}

build_trinity() {
    genomics_build jellyfish "$GEN/Jellyfish/install/bin/jellyfish"
    genomics_build samtools "$SAMTOOLS"
    genomics_build trinity "$GEN/trinityrnaseq/Inchworm/bin/inchworm"
    genomics_pairs SRR5666975 "$PAIRS"
}

run_trinity() {
    genomics_prepare_run "$1"
    # dataVis: Trinity's helper scripts need a Python with numpy
    genomics_launch "$GEN/trinityrnaseq/Trinity" "--seqType fq --left $R1 --right $R2 --CPU $GT --max_memory 50G --no_salmon --no_bowtie --output trinity_out" \
        "export PATH=$JAVA17/bin:$GEN/samtools:$GEN/Jellyfish/install/bin:$HOME/miniconda3/envs/dataVis/bin:/usr/bin:/bin"
}

clean_trinity() { stop_bwmon; }
