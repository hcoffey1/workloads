#!/bin/bash
#
# setup.sh - build all workloads in this suite.
#
# Prerequisites (submodules, system packages, conda env) are installed serially
# first, then each workload is built as a concurrent background job. Per-job
# status and timing are collected and written to setup_summary.log.
#
# Usage:
#   ./setup.sh                   run prereqs + every build job
#   ./setup.sh <job> [job...]    run only the named jobs, e.g. `./setup.sh liblinear graph500`.
#                                prereqs are skipped unless `prereqs` is named.
#                                Job names match build_<job>() (see the run_job list at the bottom).
#                                `genomics` stands for every tool under genomics/.
#
# Tunables (env overrides):
#   MAX_PARALLEL  max number of build jobs to run at once   (default 4)
#   J             -j parallelism passed to each make        (default 4)
#   LOGDIR        directory for per-job logs/status         (default ./setup_logs)
#   BUILD_SPEC=0  skip the (heavy) SPEC CPU2017 build
#   SPEC_SRC      path to a SPEC CPU2017 install            (default /proj/instrument-PG0/spec)
#   BUILD_SPEC2026=0  skip the (heavy) SPEC CPU2026 build
#   SPEC2026_ISO  path to the CPU2026 ISO   (default /proj/instrument-PG0/cpu2026-1.0.1.iso)
#   QWEN_MOE_QUANT  quant of the Qwen3-30B-A3B GGUF fetched by llama_models (default Q8_0, 32.5GB)

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT" || exit 1

MAX_PARALLEL="${MAX_PARALLEL:-8}"
J="${J:-16}"
LOGDIR="${LOGDIR:-$ROOT/setup_logs}"
SUMMARY="${SUMMARY:-$ROOT/setup_summary.log}"

# Optional job filter (positional args). Empty = run everything.
GENOMICS=(spades megahit velvet canu flye hifiasm trinity jellyfish kmc bwa bwa_mem2 samtools gatk verkko)
declare -a JOB_FILTER=()
for _job in "$@"; do
    if [[ "$_job" == genomics ]]; then JOB_FILTER+=("${GENOMICS[@]}"); else JOB_FILTER+=("$_job"); fi
done

mkdir -p "$LOGDIR"
rm -f "$LOGDIR"/*.status   # clear stale results from a previous run

declare -a JOB_NAMES=()

# ----------------------------------------------------------------------------
# Helpers
# ----------------------------------------------------------------------------

fmt_time() { printf '%dm%02ds' $(( $1 / 60 )) $(( $1 % 60 )); }

# apply_patch <patchfile> - idempotently apply a git patch from the cwd.
# Skips if the patch is already applied so re-running setup.sh is safe.
apply_patch() {
    local p="$1"
    if git apply --reverse --check "$p" 2>/dev/null; then
        echo "patch already applied: $p"
    elif git apply --check "$p" 2>/dev/null; then
        git apply "$p" && echo "applied patch: $p"
    else
        echo "WARNING: patch $p does not apply cleanly; attempting anyway" >&2
        git apply "$p"
    fi
}

# _exec_job <name> <cmd...> - run a build, capturing log, exit code and elapsed
# time. Each build runs under `set -e` so the first failing command propagates.
# Exit code 100 from a build is treated as a deliberate SKIP.
_exec_job() {
    local name="$1"; shift
    local log="$LOGDIR/${name}.log"
    local status="$LOGDIR/${name}.status"
    local start end rc
    start=$(date +%s)
    # NB: run the subshell as a *standalone* command, not as an `if` condition.
    # Bash ignores `set -e` for a command used as an if/while/&&/|| condition
    # (even an explicit `set -e` inside it), which would silently mask failures.
    ( set -e; "$@" ) >"$log" 2>&1
    rc=$?
    end=$(date +%s)
    printf '%s|%s|%s\n' "$name" "$rc" "$((end - start))" >"$status"
    return "$rc"
}

# throttle - block until fewer than MAX_PARALLEL background jobs are running.
throttle() {
    while (( $(jobs -rp | wc -l) >= MAX_PARALLEL )); do
        wait -n 2>/dev/null || true
    done
}

# job_selected <name> - true if no filter was given or <name> is in it.
job_selected() {
    (( ${#JOB_FILTER[@]} == 0 )) && return 0
    local j
    for j in "${JOB_FILTER[@]}"; do [[ "$j" == "$1" ]] && return 0; done
    return 1
}

# run_job <name> <cmd...> - launch a build concurrently, respecting MAX_PARALLEL.
# Jobs excluded by the filter are not launched and don't appear in the summary.
run_job() {
    local name="$1"
    job_selected "$name" || return 0
    JOB_NAMES+=("$name")
    throttle
    echo ">> launching: $name (log: $LOGDIR/${name}.log)"
    _exec_job "$@" &
}

# ----------------------------------------------------------------------------
# Prerequisites (serial - the parallel builds depend on these)
# ----------------------------------------------------------------------------

prereqs() {
    # --recursive: several submodules (e.g. NPB-CPP) carry nested content that
    # the builds cd straight into -- build_npb needs NPB-CPP/libs/tbb-2020.1.
    # --force: a plain `submodule update` is a NO-OP when the recorded SHA
    # already matches, even if the submodule's working tree has been emptied.
    # That is exactly how build_npb failed across a whole fleet: NPB-CPP was
    # registered and "clean" at the right commit, but every file in it was
    # staged-deleted, so setup silently shipped an empty tree and the build died
    # on `cd NPB-CPP/libs/tbb-2020.1`. --force re-checks-out the worktree.
    # GitHub submodules fetch over SSH. .gitmodules already uses SSH URLs;
    # `sync` pushes them into .git/config for checkouts initialized under the
    # old HTTPS URLs, and the insteadOf rewrite covers nested submodules whose
    # .gitmodules we don't control (GIT_CONFIG_PARAMETERS reaches child gits).
    git submodule sync --recursive
    # silo stays on HTTPS (Bitbucket) and prompts for a password. Clone it
    # first so the prompt appears immediately rather than after every other
    # submodule has been fetched; the full update below then finds it present.
    git submodule update --init --recursive --force silo
    # --jobs: clone submodules in parallel (override with SUBMODULE_JOBS).
    git -c url."git@github.com:".insteadOf="https://github.com/" \
        submodule update --init --recursive --force --jobs "${SUBMODULE_JOBS:-8}"

    sudo apt-get update
    # intel-mkl (Faiss BLAS backend) prompts a license UI that breaks headless
    # installs; force noninteractive + keep existing config files. openjdk is for
    # the renaissance Java benchmarks, python3.10-venv/-dev for ANN-SoLo,
    # libevent-dev/maven for memcached (server build + YCSB client).
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
        -o Dpkg::Options::="--force-confdef" \
        -o Dpkg::Options::="--force-confold" \
        libnuma-dev libpmem-dev libaio-dev libssl-dev mpich intel-mkl \
        openjdk-21-jdk python3.10-venv python3.10-dev htop \
        libevent-dev maven \
        autoconf automake libtool \
        libdb-dev libdb++-dev `# Silo (autotools + Berkeley DB db_cxx.h)` \
        cmake                 `# CacheLib (FastFloat install below)` \
        libbz2-dev liblzma-dev libcurl4-openssl-dev libboost-dev libtbb-dev \
        gawk ruby git-lfs openjdk-17-jdk-headless `# genomics/`
    sudo gem install yaggo    # Jellyfish: generates its option parsers

    # CacheLib: folly needs FastFloat, which jammy doesn't package and CacheLib's
    # contrib/build.sh doesn't build. Header-only, so install the submodule into
    # the prefix build.sh searches (CacheLib/opt/cachelib) -- no sudo needed.
    cmake -S "$ROOT/CacheLib/cachelib/external/fast_float" -B "$ROOT/CacheLib/build-fast_float" \
        -DFASTFLOAT_TEST=OFF -DCMAKE_INSTALL_PREFIX="$ROOT/CacheLib/opt/cachelib" &&
        cmake --install "$ROOT/CacheLib/build-fast_float" || return 1

    # Miniconda (headless) + dataVis env for plotting/analysis.  Delegated to the
    # cluster's single source of truth so every provisioning path builds conda the
    # same, verified way (it installs miniconda if absent, repairs base so it can
    # solve, and builds+verifies dataVis -- failing loudly if it can't).  Override
    # the location with ENSURE_CONDA if this ever runs off the instrument-PG0 share.
    local ensure_conda="${ENSURE_CONDA:-/proj/instrument-PG0/ensure_conda.sh}"
    if [[ -r "$ensure_conda" ]]; then
        bash "$ensure_conda"
    else
        echo "ERROR: ensure_conda.sh not found at $ensure_conda (set ENSURE_CONDA)" >&2
        return 1
    fi
}

# ----------------------------------------------------------------------------
# Per-workload build functions
# ----------------------------------------------------------------------------

build_cipp() {
    cd "$ROOT/scripts/cipp-workspace/tools"
    make clean
    make ARCH=haswell -j"$J"
}

build_pebs() {
    cd "$ROOT/scripts/PEBS_page_tracking"
    make -j"$J"
}

build_flexkvs() {
    cd "$ROOT/flexkvs"
    make -j"$J"
}

build_gapbs() {
    cd "$ROOT/gapbs"
    make bench-graphs -j2
    make -j"$J"
}

build_graph500() {
    cd "$ROOT/graph500"
    cp make-incs/make.inc-gcc make.inc
    #Change makefile gcc version and enable openmp
    sed -i -e 's/^CC = gcc-4.6/CC = gcc/' \
        -e 's/^# \(BUILD_OPENMP = Yes\)/\1/' \
        -e 's/^# \(CFLAGS_OPENMP = -fopenmp\)/\1/' make.inc
    make -j"$J"
}

build_liblinear() {
    cd "$ROOT/liblinear-2.47"
    if [[ ! -f kdd12 ]]; then
        wget https://www.csie.ntu.edu.tw/~cjlin/libsvmtools/datasets/binary/kdd12.xz
        unxz kdd12.xz   # removes the .xz on success
    fi
    make -j"$J"
}

# MoE model + WildChat replay prompts for llama.cpp (-w qwen). llama.cpp/models/*
# is gitignored by the submodule. wget -c resumes partial files and no-ops on complete ones.
build_llama_models() {
    local quant="${QWEN_MOE_QUANT:-Q8_0}"
    local file="Qwen3-30B-A3B-${quant}.gguf"
    mkdir -p "$ROOT/llama.cpp/models"
    wget -c -O "$ROOT/llama.cpp/models/$file" \
        "https://huggingface.co/Qwen/Qwen3-30B-A3B-GGUF/resolve/main/$file"
    echo "model ready: $ROOT/llama.cpp/models/$file"

    # Replay prompts for -w qwen: one WildChat-1M shard (ODC-BY, ungated) -> JSONL
    # pool. Needs pyarrow from the dataVis env that prereqs provisions.
    local wc="$ROOT/llama.cpp/models/wildchat"
    mkdir -p "$wc"
    wget -c -O "$wc/train-00000-of-00014.parquet" \
        "https://huggingface.co/datasets/allenai/WildChat-1M/resolve/main/data/train-00000-of-00014.parquet"
    "${CONDA_HOME:-$HOME/miniconda3}/bin/conda" run -n dataVis python -I \
        "$ROOT/scripts/workloads/wildchat_prompts.py" \
        "$wc/train-00000-of-00014.parquet" "$wc/prompts.jsonl"
    # Domain-blocked set (code, math/science, creative, non-English): LLAMA_REPLAY_PROMPTS=$wc/prompts_domains.jsonl
    "${CONDA_HOME:-$HOME/miniconda3}/bin/conda" run -n dataVis python -I \
        "$ROOT/scripts/workloads/wildchat_domain_prompts.py" \
        "$wc/train-00000-of-00014.parquet" "$wc/prompts_domains.jsonl"
}

# Mixtral-8x7B-Instruct Q4_K_M for -w mixtral (28.4GB). TheBloke's GGUFs predate merged
# *_exps tensors and fail to load; this conversion is checked against its published sha256.
build_llama_mixtral() {
    local f="$ROOT/llama.cpp/models/Mixtral-8x7B-Instruct-v0.1-Q4_K_M.gguf"
    wget -c -O "$f" \
        "https://huggingface.co/worthdoing/Mixtral-8x7B-Instruct-v0.1-GGUF/resolve/main/mixtral-8x7b-instruct-v0.1-Q4_K_M-worthdoing.gguf"
    echo "33da0b0c038f0d2f779c5c4777e167832e8a18f8bbad0fa196c4bfa81e5cea0a  $f" | sha256sum -c -
}

build_merci() {
    cd "$ROOT/MERCI"
    local base="https://pages.cs.wisc.edu/~apoduval/MERCI/data"
    mkdir -p data/4_filtered/amazon_All
    wget -nc -P data/4_filtered/amazon_All \
        "$base/4_filtered/amazon_All/amazon_All_test_filtered.txt" \
        "$base/4_filtered/amazon_All/amazon_All_train_filtered.txt"

    mkdir -p data/5_patoh/amazon_All/partition_2748/
    wget -nc -P data/5_patoh/amazon_All/partition_2748/ \
        "$base/5_patoh/amazon_All/partition_2748/amazon_All_train_filtered.txt.part.2748"

    cd 4_performance_evaluation
    mkdir -p bin
    make -j"$J"
}

build_silo() {
    cd "$ROOT/silo/silo"
    ( cd third-party/lz4 && make library )
    apply_patch ../../patches/silo.patch
    # Generate masstree/config.h SERIALLY before the parallel build below.
    # Its Makefile rule starts with `rm -f masstree/config.h`, while the
    # auto-generated .d files (shipped with the prebuilt .o tree in the deploy
    # rsync) name that header as 'benchmarks/../masstree/config.h'. No rule
    # matches that unnormalized path, so make can only satisfy it if the file
    # already exists. Under -j the `rm -f` can land while another branch is
    # resolving it, and the build dies with
    #   No rule to make target 'benchmarks/../masstree/config.h'
    # in ~12s. Building it single-threaded first closes that window.
    make masstree/config.h
    make dbtest -j"$J"
}

build_xsbench() {
    cd "$ROOT/XSBench/openmp-threading"
    make -j"$J"
}

build_btree() {
    cd "$ROOT/mitosis-workload-btree"
    make -j"$J"
}

build_npb() {
    cd "$ROOT/NPB-CPP/libs/tbb-2020.1"
    make -j"$J"
    # Make the env-source helper executable (build dir name encodes toolchain).
    chmod +x ./build/*/tbbvars.sh
}

build_minimap2() {
    cd "$ROOT/minimap2"
    git -c url."git@github.com:".insteadOf="https://github.com/" \
        submodule update --init --recursive
}

# genomics/: memory-study tools, pinned to the commits profiled in ExperimentDashboard (2026_12_14 to 2026_12_20 tabs).
build_spades()   { cd "$ROOT/genomics/spades"; PREFIX="$PWD/install" ./spades_compile.sh -j"$J"; }
build_megahit()  { cd "$ROOT/genomics/megahit"; cmake -S . -B build -DCMAKE_BUILD_TYPE=Release; make -C build -j"$J"; }
build_velvet()   { make -C "$ROOT/genomics/velvet" MAXKMERLENGTH=63 OPENMP=1; }
build_canu()     { make -C "$ROOT/genomics/canu/src" -j"$J"; }
build_flye()     { make -C "$ROOT/genomics/Flye" -j1; }    # its makefile races with -j
build_hifiasm()  { make -C "$ROOT/genomics/hifiasm" -j"$J"; }
build_trinity()  { make -C "$ROOT/genomics/trinityrnaseq" -j"$J"; }    # needs jellyfish and samtools on PATH to run
build_kmc()      { make -C "$ROOT/genomics/KMC" -j"$J" kmc kmc_dump kmc_tools; }    # the Python bindings do not build
build_bwa()      { make -C "$ROOT/genomics/bwa" -j"$J"; }
build_bwa_mem2() { make -C "$ROOT/genomics/bwa-mem2" -j"$J" arch=native; }
build_jellyfish() {
    cd "$ROOT/genomics/Jellyfish"
    autoreconf -i
    ./configure --prefix="$PWD/install"
    make -j"$J"
    make install
}
build_samtools() {    # links against the sibling htslib
    cd "$ROOT/genomics/htslib"
    autoreconf -i
    ./configure
    make -j"$J"
    cd ../samtools
    autoheader
    autoconf -Wno-syntax
    ./configure
    make -j"$J"
}
build_gatk() {
    cd "$ROOT/genomics/gatk"
    git lfs install --local
    # git-lfs does not apply the prereqs' HTTPS-to-SSH rewrite, so fetch over public HTTPS
    git config lfs.url https://github.com/broadinstitute/gatk.git/info/lfs
    JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64 ./gradlew localJar
}
build_verkko() {    # the bioconda build that was profiled; genomics/verkko is the same release's source
    local conda="$HOME/miniconda3/bin/conda"
    [[ -x "$HOME/miniconda3/envs/verkko/bin/verkko" ]] && return 0
    "$conda" create -y -n verkko --override-channels -c conda-forge -c bioconda --strict-channel-priority verkko=2.3.2
}

# neuro/: SLANT-27 runs from its authors' CPU container (7.6 GB unpacked), pinned to the image that was profiled.
build_slant() {
    local env="$HOME/miniconda3/envs/apptainer" img="$ROOT/neuro/slant_cpu"
    [[ -x "$env/bin/apptainer" ]] ||
        "$HOME/miniconda3/bin/conda" create -y -n apptainer --override-channels -c conda-forge apptainer=1.6.0
    [[ -d "$img" ]] && return 0
    export PATH="$env/bin:$PATH" APPTAINER_TMPDIR="$ROOT/neuro/tmp" APPTAINER_CACHEDIR="$ROOT/neuro/tmp/cache"
    mkdir -p "$APPTAINER_CACHEDIR"
    # build under another name, so an interrupted build is not taken for a finished one
    apptainer build --force --sandbox "$img.partial" \
        docker://masidocker/public@sha256:e76687422e2aadf3ab2ff329eb1829b9dbbf6440e8f1569cecf5bf8fe8ec0462
    mv "$img.partial" "$img"
    rm -rf "$ROOT/neuro/tmp"
}

# SPEC CPU2017: copies a SPEC install locally, writes a clean (non-XRay) -O3 gcc
# config, then builds and stages refrate run dirs for the memory-intensive
# subset used by scripts/workloads/spec.sh. Heavy (~9GB copy + compile). Returns
# 100 (SKIPPED) when disabled or when the source tree is absent.
build_spec() {
    local SPEC_SRC="${SPEC_SRC:-/proj/instrument-PG0/spec}"
    local SPEC_DEST="${SPEC_DEST:-$HOME/spec}"

    if [[ "${BUILD_SPEC:-1}" == "0" ]]; then
        echo "[spec] BUILD_SPEC=0; skipping SPEC build."
        return 100
    fi
    if [[ ! -d "$SPEC_SRC" ]]; then
        echo "[spec] SPEC source not found at $SPEC_SRC; skipping SPEC build."
        echo "[spec] To enable, set SPEC_SRC=/path/to/spec and re-run."
        return 100
    fi

    echo "[spec] installing build toolchain (gcc/g++/gfortran/rsync)"
    # DPkg::Lock::Timeout waits out a concurrent apt (e.g. build_spec2026 running
    # in parallel) instead of failing with apt's exit 100 on a dpkg-lock clash.
    sudo apt-get install -y -o DPkg::Lock::Timeout=600 gcc g++ gfortran rsync

    # Memory-intensive subset that builds cleanly with system gcc/gfortran 11
    # (see docs/spec2017_integration.md). 503.bwaves_r is multi-invocation
    # (4 sub-runs, tracked independently). 510.parest_r is intentionally
    # excluded: its deal.II sources don't compile with gcc 11.
    local SPEC_BENCHMARKS="${SPEC_BENCHMARKS:-505.mcf_r 503.bwaves_r 519.lbm_r 520.omnetpp_r 523.xalancbmk_r 507.cactuBSSN_r 549.fotonik3d_r 554.roms_r 531.deepsjeng_r}"

    echo "[spec] copying $SPEC_SRC -> $SPEC_DEST"
    mkdir -p "$SPEC_DEST"
    # Skip the source tarball, prior (XRay) build artifacts, and results; we rebuild clean.
    rsync -a \
        --exclude 'cpu2017.tar.xz' \
        --exclude 'result/' \
        --exclude '*.log' \
        --exclude 'benchspec/CPU/*/run/' \
        --exclude 'benchspec/CPU/*/build/' \
        --exclude 'benchspec/CPU/*/exe/' \
        "$SPEC_SRC/" "$SPEC_DEST/"

    echo "[spec] writing clean-gcc config (system gcc, -O3 -march=native, no XRay)"
    cp "$SPEC_DEST/config/Example-gcc-linux-x86.cfg" "$SPEC_DEST/config/clean-gcc.cfg"
    sed -i -E 's|(define[[:space:]]+gcc_dir[[:space:]]+).*|\1/usr|' "$SPEC_DEST/config/clean-gcc.cfg"
    sed -i 's|%define label mytest|%define label clean|' "$SPEC_DEST/config/clean-gcc.cfg"
    # gcc 11 defaults to gnu++17, whose 3-arg std::hypot overload breaks
    # omnetpp's Define_Function3(SPEC_HYPOT,2,...) registration at runtime.
    # Build it against pre-C++17.
    cat >> "$SPEC_DEST/config/clean-gcc.cfg" <<'CFG'

520.omnetpp_r:  #lang='CXX'
   CXXPORTABILITY = -std=gnu++14
CFG

    cd "$SPEC_DEST"
    source ./shrc
    echo "[spec] building: $SPEC_BENCHMARKS"
    runcpu --config=clean-gcc --action=build $SPEC_BENCHMARKS
    echo "[spec] staging refrate run dirs: $SPEC_BENCHMARKS"
    # --action=setup only stages run dirs (runs nothing), so runcpu's epilogue
    # exits non-zero with "No output files were found to compare". That's cosmetic
    # here; the run dirs are still staged, so don't let it fail the build.
    runcpu --config=clean-gcc --action=setup --size=ref $SPEC_BENCHMARKS || true
    echo "[spec] done. Run with: ./run.sh -b spec -w mcf -o results/spec_test"
}

# ----------------------------------------------------------------------------
# SPEC CPU2026 (a.k.a. SPEC CPU v8 / cpuv8): installs the suite *from the ISO*
# via SPEC's install.sh, writes a clean (non-XRay) -O3 gcc config, then builds
# and stages refrate run dirs for the memory-intensive subset used by
# scripts/workloads/spec2026.sh. Heavy (~3.8GB extract + compile). Returns
# 100 (SKIPPED) when disabled or when the ISO is absent.
# See docs/spec2026_integration.md.
# ----------------------------------------------------------------------------
build_spec2026() {
    # Delegate to the single source-of-truth provisioner, shared with the sweep's
    # lazy auto-build (scripts/workloads/spec2026.sh). It handles the
    # BUILD_SPEC2026=0 / ISO-absent skips (returns 100 = SKIPPED), the ISO
    # loop-mount + install.sh, the clean-gcc config, and the runcpu build/setup
    # of the memory-intensive subset. Per-benchmark portability stanzas (for
    # system gcc/gfortran 11) get appended to clean-gcc.cfg there as build breaks
    # surface; the CPU2017 analog needed -std=gnu++14 for omnetpp.
    source "$ROOT/scripts/workloads/spec2026_provision.sh"
    provision_spec2026_suite
    local rc=$?
    (( rc == 0 )) && echo "[spec2026] done. Run with: ./run.sh -b spec2026 -w lbm -o results/spec2026_test"
    return $rc
}

# ----------------------------------------------------------------------------
# Summary report
# ----------------------------------------------------------------------------

write_summary() {
    {
        echo "===================================================================="
        echo " Setup Summary  -  $(date '+%F %T')"
        echo " Per-job logs: $LOGDIR"
        echo "===================================================================="
        printf '%-14s %-9s %9s\n' "JOB" "STATUS" "TIME"
        printf '%-14s %-9s %9s\n' "--------------" "---------" "---------"

        local ok=0 fail=0 skip=0
        local -a failed_names=()
        for name in "${JOB_NAMES[@]}"; do
            local sf="$LOGDIR/${name}.status"
            if [[ ! -f "$sf" ]]; then
                printf '%-14s %-9s %9s\n' "$name" "NORESULT" "-"
                fail=$((fail + 1)); failed_names+=("$name"); continue
            fi
            local n rc secs
            IFS='|' read -r n rc secs < "$sf"
            local st
            case "$rc" in
                0)   st="OK";      ok=$((ok + 1)) ;;
                100) st="SKIPPED"; skip=$((skip + 1)) ;;
                *)   st="FAILED";  fail=$((fail + 1)); failed_names+=("$name (rc=$rc)") ;;
            esac
            printf '%-14s %-9s %9s\n' "$name" "$st" "$(fmt_time "$secs")"
        done

        echo "--------------------------------------------------------------------"
        echo "Total: ${#JOB_NAMES[@]}   OK: $ok   FAILED: $fail   SKIPPED: $skip"
        if (( fail > 0 )); then
            echo "Failed: ${failed_names[*]}"
            echo "Inspect logs in $LOGDIR/<job>.log"
        fi
    } | tee "$SUMMARY"
}

# ----------------------------------------------------------------------------
# Main
# ----------------------------------------------------------------------------

# Validate the job filter now that the build_* functions are defined.
for _job in "${JOB_FILTER[@]}"; do
    if [[ "$_job" != prereqs ]] && ! declare -F "build_$_job" >/dev/null; then
        echo "setup.sh: unknown job '$_job'. Valid jobs: prereqs" \
            $(declare -F | awk '$3 ~ /^build_/ {sub(/^build_/, "", $3); print $3}') >&2
        exit 2
    fi
done

echo "setup.sh: MAX_PARALLEL=$MAX_PARALLEL  J=$J  LOGDIR=$LOGDIR"
(( ${#JOB_FILTER[@]} )) && echo "setup.sh: job filter: ${JOB_FILTER[*]}"
SETUP_START=$(date +%s)

# Prerequisites run serially since the parallel builds depend on them.
# With a job filter, they only run if `prereqs` is explicitly named.
if job_selected prereqs; then
    echo ">> prerequisites (submodules, apt packages, conda env)"
    JOB_NAMES+=("prereqs")
    _exec_job prereqs prereqs || echo "WARNING: prereqs reported errors; continuing with builds" >&2
fi

# Concurrent per-workload builds.
run_job cipp       build_cipp
run_job pebs       build_pebs
run_job flexkvs    build_flexkvs
run_job gapbs      build_gapbs
run_job graph500   build_graph500
run_job liblinear  build_liblinear
run_job llama_models build_llama_models
# opt-in only (28GB): runs when named, e.g. ./setup.sh llama_mixtral
[[ " ${JOB_FILTER[*]} " == *" llama_mixtral "* ]] && run_job llama_mixtral build_llama_mixtral
run_job merci      build_merci
run_job silo       build_silo
run_job xsbench    build_xsbench
run_job btree      build_btree
run_job npb        build_npb
run_job minimap2   build_minimap2
for _job in "${GENOMICS[@]}"; do run_job "$_job" "build_$_job"; done
run_job slant      build_slant
run_job spec       build_spec
run_job spec2026   build_spec2026

# Wait for all background builds to finish.
wait

SETUP_END=$(date +%s)
echo
write_summary
echo
echo "Total setup time: $(fmt_time $((SETUP_END - SETUP_START)))"

# Exit non-zero if any job failed (skips/oks are fine).
for name in "${JOB_NAMES[@]}"; do
    sf="$LOGDIR/${name}.status"
    [[ -f "$sf" ]] || exit 1
    IFS='|' read -r _ rc _ < "$sf"
    [[ "$rc" == 0 || "$rc" == 100 ]] || exit 1
done
exit 0
