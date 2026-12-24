#!/bin/bash
# SPAdes short-read assembly, A. thaliana Illumina reads. SPADES_PAIRS overrides the read pairs.
source "$CUR_PATH/scripts/genomics_common.sh"

config_spades() {
    genomics_size "$2" 900000 10000000
    PAIRS="${SPADES_PAIRS:-$SIZE}"
}

build_spades() {
    genomics_build spades "$GEN/spades/install/bin/spades.py"
    genomics_pairs ERR1404750 "$PAIRS"
}

run_spades() {
    genomics_prepare_run "$1"
    genomics_launch "$GEN/spades/install/bin/spades.py" "-1 $R1 -2 $R2 -t $GT -m 90 -o out"
}

clean_spades() { stop_bwmon; }
