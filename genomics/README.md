# Genomics workloads

| Suite (`-b`) | What it does | `-w` |
|---|---|---|
| `spades` | Assembles a genome from short reads | `15m`, `1h` |
| `velvet` | Assembles a genome from short reads (outdated) | `15m`, `1h` |
| `flye` | Assembles a genome from long reads | `15m`, `1h` |
| `canu` | Assembles a genome from long reads (end-of-life) | `15m`, `1h` |
| `verkko` | Assembles a genome from two kinds of long reads; replaces Canu | `15m`, `1h` |
| `hifiasm` | Assembles a genome from accurate long reads | `15m` |
| `megahit` | Assembles short reads, built for mixed-species samples | `15m` |
| `trinity` | Assembles RNA transcripts | `15m` |
| `jellyfish` | Counts k-mers (short DNA substrings) | `15m` |
| `kmc` | Counts k-mers, spilling to disk | `15m` |
| `minimap2` | Aligns reads to a reference genome | `15m` |
| `bwa_mem2` | Aligns reads to a reference genome | `15m` |
| `variant_calling` | bwa → samtools → GATK: align, sort, find variants | `15m` per stage |

```bash
./setup.sh genomics                          # build
./run.sh -b verkko -w 1h -o results/verkko   # run
```

The first run downloads its inputs to `genomics/data` (change with `GENOMICS_DATA`). Times are for 32 threads
(`GENOMICS_THREADS`) without tiered memory; `run.sh` uses slow-tier memory by default, so expect longer.
