#!/bin/bash
# Jellyfish k-mer counting, all A. thaliana Illumina reads. 5 threads (JF_THREADS): at 32 it finishes in 1-3 min.
source "$CUR_PATH/scripts/genomics_common.sh"

config_jellyfish() {
    genomics_size "$2" 5
    JF_T="${JF_THREADS:-$SIZE}"
}

build_jellyfish() {
    genomics_build jellyfish "$GEN/Jellyfish/install/bin/jellyfish"
    genomics_sra ERR1404750 1; R1="$OUT"
    genomics_sra ERR1404750 2; R2="$OUT"
}

run_jellyfish() {
    genomics_prepare_run "$1"
    genomics_launch "$GEN/Jellyfish/install/bin/jellyfish" "count -m 31 -s 6G -t $JF_T -C -o k31.jf $R1 $R2"
}

clean_jellyfish() { stop_bwmon; }
