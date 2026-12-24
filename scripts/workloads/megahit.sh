#!/bin/bash
# MEGAHIT short-read assembly, A. thaliana Illumina reads. MEGAHIT_PAIRS overrides the read pairs.
source "$CUR_PATH/scripts/genomics_common.sh"

config_megahit() {
    genomics_size "$2" 16000000
    PAIRS="${MEGAHIT_PAIRS:-$SIZE}"
}

build_megahit() {
    genomics_build megahit "$GEN/megahit/build/megahit"
    genomics_pairs ERR1404750 "$PAIRS"
}

run_megahit() {
    genomics_prepare_run "$1"
    genomics_launch "$GEN/megahit/build/megahit" "-1 $R1 -2 $R2 -t $GT -o out"
}

clean_megahit() { stop_bwmon; }
