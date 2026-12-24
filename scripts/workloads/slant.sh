#!/bin/bash
# SLANT-27 brain MRI segmentation, from its authors' CPU container. One size, `-w 1scan`: a scan is the smallest unit
# and takes ~2 h (27 tiles of ~4 min and ~46 GB, then ~30 min under 1 GB).
source "$CUR_PATH/scripts/genomics_common.sh"

config_slant() {
    [[ "$2" == 1scan ]] || { echo "ERROR: unknown workload '$2' for slant (expected 1scan)" >&2; return 1; }
    APPTAINER="$HOME/miniconda3/envs/apptainer/bin/apptainer"
}

build_slant() { [[ -d "$CUR_PATH/neuro/slant_cpu" && -x "$APPTAINER" ]] || "$CUR_PATH/setup.sh" slant; }

run_slant() {
    genomics_prepare_run "$1"
    mkdir "$GWORK/in" "$GWORK/out" "$GWORK/tmp"
    cp "$CUR_PATH/neuro/SLANTbrainSeg/model_zoo/SLANT_nifti_cpu/input_dir/NIFTI/test_volume.nii.gz" "$GWORK/in/subj1.nii.gz"
    genomics_launch "$APPTAINER" "run -e -B $GWORK/in:/INPUTS -B $GWORK/out:/OUTPUTS -B $GWORK/tmp:/tmp $CUR_PATH/neuro/slant_cpu /extra/run_deep_brain_seg.sh" \
        "export PATH=$(dirname "$APPTAINER"):/usr/bin:/bin"
}

clean_slant() { stop_bwmon; }
