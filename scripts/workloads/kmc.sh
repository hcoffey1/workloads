#!/bin/bash
# KMC k-mer counting, all A. thaliana DNA and RNA short reads. 3 threads (KMC_THREADS): at 32 it finishes in 1-3 min.
source "$CUR_PATH/scripts/genomics_common.sh"

config_kmc() {
    genomics_size "$2" 3
    KMC_T="${KMC_THREADS:-$SIZE}"
}

build_kmc() {
    genomics_build kmc "$GEN/KMC/bin/kmc"
    local a m; KMC_READS=()
    for a in ERR1404750 SRR5666975; do for m in 1 2; do genomics_sra $a $m; KMC_READS+=("$OUT"); done; done
}

run_kmc() {
    genomics_prepare_run "$1"
    mkdir "$GWORK/tmp"
    printf '%s\n' "${KMC_READS[@]}" > "$GWORK/list"
    genomics_launch "$GEN/KMC/bin/kmc" "-k31 -t$KMC_T -m48 @list k31 tmp"
}

clean_kmc() { stop_bwmon; }
