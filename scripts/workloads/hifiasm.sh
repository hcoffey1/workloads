#!/bin/bash
# hifiasm assembly, A. thaliana PacBio HiFi reads. HIFIASM_READS overrides the read count.
source "$CUR_PATH/scripts/genomics_common.sh"

config_hifiasm() {
    genomics_size "$2" 150000
    READS_N="${HIFIASM_READS:-$SIZE}"
}

build_hifiasm() {
    genomics_build hifiasm "$GEN/hifiasm/hifiasm"
    genomics_sra ERR11437314; genomics_first "$READS_N"; READS="$OUT"
}

run_hifiasm() {
    genomics_prepare_run "$1"
    genomics_launch "$GEN/hifiasm/hifiasm" "-o asm -t $GT $READS"
}

clean_hifiasm() { stop_bwmon; }
