#!/bin/bash
# bwa -> samtools -> GATK, human HG002 reads against GRCh38. ~15 min per stage, ~45 min in total. BWA_PAIRS overrides the read pairs.
source "$CUR_PATH/scripts/genomics_common.sh"

config_variant_calling() {
    genomics_size "$2" 8000000
    PAIRS="${BWA_PAIRS:-$SIZE}"
}

build_variant_calling() {
    genomics_build bwa "$GEN/bwa/bwa"
    genomics_build samtools "$SAMTOOLS"
    genomics_build gatk "$(compgen -G "$GEN/gatk/build/libs/gatk-package-*-local.jar" > /dev/null && echo "$GEN/gatk/gatk")"
    genomics_pairs hg002 "$PAIRS"
    VC_REF="$GDATA/grch38_bwa/ref.fa"
    mkdir -p "$GDATA/grch38_bwa"
    if [[ ! -s "$VC_REF" ]]; then genomics_ref GRCh38; ln -f "$OUT" "$VC_REF"; fi
    [[ -s "$VC_REF.sa" ]] || "$GEN/bwa/bwa" index "$VC_REF"    # one-off, about an hour
    [[ -s "$VC_REF.fai" ]] || "$SAMTOOLS" faidx "$VC_REF"
    [[ -s "${VC_REF%.fa}.dict" ]] || JAVA_HOME=$JAVA17 PATH="$JAVA17/bin:$PATH" "$GEN/gatk/gatk" CreateSequenceDictionary -R "$VC_REF"
}

run_variant_calling() {
    genomics_prepare_run "$1"
    genomics_launch_steps "$GEN/bwa/bwa mem -t $GT -R '@RG\\tID:a\\tSM:HG002' $VC_REF $R1 $R2 > aln.sam
$SAMTOOLS sort -@ $GT -m 2G -o aln.bam aln.sam
$SAMTOOLS index aln.bam
for c in chr1 chr2; do $SAMTOOLS mpileup -f $VC_REF -r \$c aln.bam; done > pileup.txt
$GEN/gatk/gatk --java-options -Xmx48g HaplotypeCaller -R $VC_REF -I aln.bam -L chr8 -O calls.vcf.gz --native-pair-hmm-threads $GT" \
        "export JAVA_HOME=$JAVA17 PATH=$JAVA17/bin:$HOME/miniconda3/envs/dataVis/bin:/usr/bin:/bin"
}

clean_variant_calling() { stop_bwmon; }
