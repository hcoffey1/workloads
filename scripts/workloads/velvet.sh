#!/bin/bash
# Velvet short-read assembly (velveth, then velvetg), A. thaliana Illumina reads. VELVET_PAIRS overrides the read pairs.
source "$CUR_PATH/scripts/genomics_common.sh"

config_velvet() {
    genomics_size "$2" 3700000 13000000
    PAIRS="${VELVET_PAIRS:-$SIZE}"
}

build_velvet() {
    genomics_build velvet "$GEN/velvet/velvetg"
    genomics_pairs ERR1404750 "$PAIRS"
}

run_velvet() {
    genomics_prepare_run "$1"
    genomics_launch_steps "$GEN/velvet/velveth out 31 -shortPaired -fastq -separate $R1 $R2
$GEN/velvet/velvetg out -exp_cov auto -cov_cutoff auto" "export OMP_NUM_THREADS=$GT"
}

clean_velvet() { stop_bwmon; }
