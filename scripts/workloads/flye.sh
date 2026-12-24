#!/bin/bash
# Flye long-read assembly, A. thaliana Nanopore reads (15m: 12 Mb of chr5; 1h: chr1, chr2, 12 Mb of chr3). FLYE_REGION overrides.
source "$CUR_PATH/scripts/genomics_common.sh"

config_flye() {
    genomics_size "$2" NC_003076.8:14000001-26000000 \
        NC_003070.9:1-30427671,NC_003071.7:1-19698289,NC_003074.8:1-12000000
    REGION="${FLYE_REGION:-$SIZE}"
}

build_flye() {
    genomics_build flye "$GEN/Flye/bin/flye"
    genomics_region ont "$REGION"; READS="$OUT"
}

run_flye() {
    genomics_prepare_run "$1"
    genomics_launch "$GEN/Flye/bin/flye" "--nano-raw $READS -g $(genomics_length "$REGION") -o out -t $GT"
}

clean_flye() { stop_bwmon; }
