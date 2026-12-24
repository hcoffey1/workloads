#!/bin/bash
# Canu long-read assembly, A. thaliana Nanopore reads from part of chr5. CANU_REGION overrides the region.
source "$CUR_PATH/scripts/genomics_common.sh"

config_canu() {
    genomics_size "$2" NC_003076.8:20000001-21600000 NC_003076.8:20000001-25000000
    REGION="${CANU_REGION:-$SIZE}"
}

build_canu() {
    genomics_build canu "$GEN/canu/build/bin/canu"
    genomics_build samtools "$SAMTOOLS"
    genomics_region ont "$REGION"; READS="$OUT"
}

run_canu() {
    genomics_prepare_run "$1"
    genomics_launch "$GEN/canu/build/bin/canu" "-p asm -d out genomeSize=$(genomics_length "$REGION") -nanopore $READS \
maxThreads=$GT corThreads=4 corPartitions=16 corPartitionMin=400 useGrid=false" \
        "export JAVA_HOME=$JAVA17 PATH=$JAVA17/bin:$GEN/samtools:/usr/bin:/bin"
}

clean_canu() { stop_bwmon; }
