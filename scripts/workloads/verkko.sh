#!/bin/bash
# Verkko HiFi + Nanopore assembly, A. thaliana chr5 (15m: 5 Mb; 1h: all 27 Mb). VERKKO_REGION overrides.
source "$CUR_PATH/scripts/genomics_common.sh"

config_verkko() {
    genomics_size "$2" NC_003076.8:20000001-25000000 NC_003076.8:1-26975502
    REGION="${VERKKO_REGION:-$SIZE}"
    # the read-to-assembly BAM merge fails on the 5 Mb input
    VERKKO_OPTS=""; [[ "$2" == 15m ]] && VERKKO_OPTS="--no-consensus-bam"
    VERKKO_BIN="${VERKKO_BIN:-$HOME/miniconda3/envs/verkko/bin}"
}

build_verkko() {
    genomics_build verkko "$VERKKO_BIN/verkko"
    genomics_region hifi "$REGION"; HIFI="$OUT"
    genomics_region ont "$REGION"; ONT="$OUT"
}

run_verkko() {
    genomics_prepare_run "$1"
    genomics_launch "$VERKKO_BIN/verkko" "-d out --hifi $HIFI --nano $ONT --local --local-cpus $GT --local-memory 90 $VERKKO_OPTS" \
        "export PATH=$VERKKO_BIN:/usr/bin:/bin"
}

clean_verkko() { stop_bwmon; }
