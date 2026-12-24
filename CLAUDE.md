# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

This is a benchmarking suite for memory-intensive workloads (high bandwidth/RSS), with a unified experiment harness for building and running diverse benchmarks with optional memory access instrumentation. It is a fork of [SujayYadalam94/workloads](https://github.com/SujayYadalam94/workloads).

## Setup

Build all workloads from scratch:
```bash
./setup.sh
```

This initializes submodules, installs system deps (`libnuma-dev libpmem-dev libaio-dev libssl-dev mpich`), applies patches from `patches/`, and builds each workload. To build only specific workloads, name them: `./setup.sh liblinear graph500` (job names match the `build_<job>()` functions; prereqs are skipped unless `prereqs` is also named).

## Running Experiments

```bash
# Minimal invocation
./run.sh -b <suite> -w <workload> -o <output_dir>

# With DAMON memory monitoring
./run.sh -b gapbs -w bfs -o results/test -i damon -s 1000 -a 50

# With Intel PEBS page tracking
./run.sh -b gapbs -w bc -o results/test -i pebs

# Multiple iterations
./run.sh -b xsbench -w xsbench -o results/multi -r 5

# With YAML config and cgroup isolation
./run.sh -b gapbs -w bfs -o results/test -f config.yaml --use-cgroup
```

Key flags: `-b` suite, `-w` workload, `-o` output dir, `-f` config YAML, `-i` instrumentation (`pebs`|`damon`), `-r` iterations, `--record-vma`, `--use-cgroup`.

## Architecture

### Harness Flow

`run.sh` is the main entry point. It:
1. Parses arguments and sources `scripts/workload_utils.sh`
2. Sources the matching workload script from `scripts/workloads/<suite>.sh`
3. Calls `config_<workload>()`, then `run_<workload>()` for each iteration

Each workload script in `scripts/workloads/` defines three functions: `config_<workload>()`, `build_<workload>()`, and `run_<workload>()`. Adding a new workload means adding a new script following this pattern.

### Workload Execution

`scripts/workload_utils.sh` provides two key helpers used by all workload scripts:

- **`generate_workload_filenames <workload>`** — sets exported vars `TIMEFILE`, `STDOUT`, `STDERR`, `BWMON`, `MPSTAT`, `PERFMON`, `CPUFREQ`, `PIDFILE`, `WRAPPER` with a consistent naming scheme: `{OUTPUT_DIR}/{suite}_{workload}_{hemem_policy}_{DRAMSIZE}_iter{N}_{metric}.txt`

- **`create_workload_wrapper <wrapper_path> <pidfile> <binary> [args] [extra_env]`** — generates a shell wrapper script that records the process PID, sets `LD_PRELOAD` (for `HEMEMPOL` memory policy interposition and `SYS_ALLOC`), then execs the workload binary under `time`.

### Memory Instrumentation

Two instrumentation backends controlled by `-i`:
- **PEBS** (`scripts/PEBS_page_tracking/`): Intel PEBS-based per-page memory access tracking. Requires the kernel patch in `patches/pebs.patch`.
- **DAMON** (`scripts/damo/`): Linux DAMON subsystem interface for memory access monitoring. Tunable via `-s` (sampling rate µs), `-a` (aggregation rate ms), `-n`/`-m` (region counts).

### Memory Policy (HeMem)

The harness supports interposing a memory allocation policy via `LD_PRELOAD` through the `HEMEMPOL` environment variable (points to a `libhemem*.so`). The policy name is extracted from the `.so` filename and embedded in output filenames. Set `DRAMSIZE` to control the DRAM size budget passed to the policy.

### Genomics tools

`genomics/` holds the genome assembly, k-mer counting and alignment tools from the memory-donor study, as submodules pinned to the commits that were profiled. Build with `./setup.sh genomics` (or one tool, e.g. `./setup.sh spades`); For Verkko that installs the conda package that was profiled (v2.3.2); `genomics/verkko` is the same release's source, not built. `minimap2` is the existing top-level submodule. They have no `run.sh` suite yet: inputs and commands are in ExperimentDashboard, `experiments/2026_12_15_genomics_vm/workloads.sh`.

### Neuroimaging

`neuro/SLANTbrainSeg` is the source of SLANT-27 (brain MRI segmentation, CPU PyTorch). It runs from its authors' container: `./setup.sh slant` unpacks the profiled image to `neuro/slant_cpu`. Test scan: `model_zoo/SLANT_nifti_cpu/input_dir/NIFTI/test_volume.nii.gz` in the submodule; one scan takes about 2 h and peaks at 46 GB. No `run.sh` suite yet; the run command is the `slant` entry in the same `workloads.sh`.

### Patches

`patches/` contains the `silo.patch` git patch that must be applied before building the `silo` submodule. `setup.sh` applies it automatically; apply individually with `git apply ../../patches/silo.patch` from within the `silo/silo` directory.

`patches/pebs-bpf-filter-large-pebs.patch` is a **kernel** patch against **Linux 7.3.4** (not applied by `setup.sh`). Stock kernels skip an event's BPF filter (`PERF_EVENT_IOC_SET_BPF`) for all but the last record of each large-PEBS batch; the patch runs it on every record so a program returning 0 drops the sample before the ring buffer. Required for zipf_bench `--perf-drop-all` / `ZIPF_BENCH_PERF_DROP_ALL=1` and ARMS's `REGENT_PEBS_DROP_ALL=1` to drop all samples. Apply with `patch -p1 < .../pebs-bpf-filter-large-pebs.patch` in a 7.3.4 source tree.

## Workload Index

| Suite flag (`-b`) | Workload flag (`-w`) | Notes |
|---|---|---|
| `graph500` | `graph500` | |
| `gapbs` | `bfs`, `sssp`, `pr`, `cc`, `bc`, `tc` | Requires graph files in `gapbs/benchmark/graphs/` |
| `xsbench` | `xsbench` | |
| `flexkvs` | `flexkvs` | |
| `silo` | `silo` | |
| `merci` | `merci` | Requires dataset download via `setup.sh` |
| `liblinear` | `liblinear` | Requires `kdd12` dataset download via `setup.sh` |
| `gups` | `gups` | |
| `btree` | `btree` | Mitosis B+tree lookups (`mitosis-workload-btree`, OpenMP). Tunables: `BTREE_THREADS` (4), `BTREE_ELEMENTS` (537M ≈ 32 GB, ~64 B/element RSS), `BTREE_LOOKUPS` (3.7B ≈ 2 min of lookups). |
| `masim` | `masim` | Memory access simulator |
| `zipf_bench` | `zipf_bench` | Page-granular Zipfian access microbench (`microbench/zipf_bench`). Tunables: `ZIPF_BENCH_BYTES` (32 GiB), `ZIPF_BENCH_HOT_FRAC`/`ZIPF_BENCH_HOT_ACCESS` (0.2/0.8 → θ solved) or `ZIPF_BENCH_THETA`, `ZIPF_BENCH_DURATION` (60 s), `ZIPF_BENCH_THREADS` (8), `ZIPF_BENCH_SHUFFLE` (1 = hot pages scattered). Workers pinned one per physical core; PEBS L3-miss sampling (`ZIPF_BENCH_PERF`=1, `ZIPF_BENCH_PERF_PERIOD` 1007, `ZIPF_BENCH_PERF_RING_PAGES` 512) writes `<base>_perf_*`; plot with `scripts/vis/plot_zipf_bench.py`. Don't combine with `-i pebs`. |
| `npb-cpp` | varies | NAS Parallel Benchmarks |
| `cloverleaf` | `cloverleaf` | |
| `minimap2` | `minimap2` | Requires genome data |
| `llama_cpp` | `llama_cpp`, `llama-cli`, `llama-server`, `qwen`, `mixtral` | Requires model weights. Default TinyLlama auto-downloads. `qwen`: single-user replay of WildChat-1M prompts on Qwen3-30B-A3B (MoE, Q8_0 32.5GB) via llama-server; model + prompts from `./setup.sh llama_models`. Tunables `LLAMA_REPLAY_N` (20), `LLAMA_THINKING` (0/1), `LLAMA_REPLAY_MAX_TOKENS` (2048, or 8192 with thinking; ctx 16384); per-request server timings in `qwen_replay_iter<N>.jsonl`. Model loads in ~3 min. `mixtral`: the same replay on Mixtral-8x7B-Instruct (8 experts, top-2, Q4_K_M 28.4GB, opt-in `./setup.sh llama_mixtral`); runs with `--no-repack` (`LLAMA_REPACK=1` re-enables) so weights keep their GGUF layout. |
| `dcperf` | varies | Meta DCPerf suite |
| `memcached` | `memcached` | |
| `cachelib` | `cachelib` | |
| `ann-solo` | `ann-solo` | |
| `mscrush` | `mscrush` | |
| `spec` | `mcf`, `bwaves`, `lbm`, `omnetpp`, `xalancbmk`, `cactuBSSN`, `fotonik3d`, `roms`, `deepsjeng` (also `leela`, `imagick`) | SPEC CPU2017 refrate, clean -O3 gcc build. Built by `./setup.sh` when the SPEC source is present (`SPEC_SRC`, default `/proj/instrument-PG0/spec`); auto-skipped otherwise, force-skip with `BUILD_SPEC=0`. Override run path with `SPEC_PATH`. `bwaves` is multi-invocation (4 independently-tracked sub-runs `spec_bwaves_1`..`spec_bwaves_4`). `parest` excluded (deal.II doesn't build with gcc 11). See `docs/spec2017_integration.md`. |
| `ogb` | `products` (ogbn-products), `papers100M` (ogbn-papers100M, opt-in heavy) | GraphSAGE mini-batch training (PyG `NeighborLoader`). Exhibits three concurrent memory patterns: sparse topology walks, random feature gathers, dense GEMM. CPU-pinned. Lazy `build_ogb` provisions a dedicated `ogb` conda env (CPU-only torch+PyG) and downloads the dataset. Tunables: `OGB_EPOCHS`, `OGB_BATCH_SIZE`, `OGB_NUM_WORKERS` (default 0 = single OMP-threaded process). See `docs/ogb_integration.md`. |
| `spec2026` | `lbm`, `fotonik3d`, `roms`, `cactus`, `omnetpp`, `gcc`, `zstd` | SPEC CPU2026 (a.k.a. SPEC CPU v8 / cpuv8) refrate, clean -O3 gcc build. **Separate suite from `spec` (CPU2017)** — disjoint benchmark set. `build_spec2026` installs *from the ISO* (`SPEC2026_ISO`, default `/proj/instrument-PG0/cpu2026-1.0.1.iso`) via SPEC's `install.sh`; auto-skipped when the ISO is absent, force-skip with `BUILD_SPEC2026=0`. Install dest `SPEC2026_DEST` (default `$HOME/spec2026`); override run path with `SPEC2026_PATH`. `gcc` is multi-invocation (independently-tracked sub-runs). Same direct-exec launch model as `spec` (runcpu builds/stages; harness execs the staged binary). See `docs/spec2026_integration.md`. |
