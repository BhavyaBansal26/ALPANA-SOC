# ALPANA32: no cache vs. L1 cache (board-measured)

Board: Nexys 4 DDR, xc7a100t, 80 MHz.
- Core: Shakti E-class, 4-stage, RV32IMAFC + single-precision FPU.
- Memory: 128 MB DDR2 through the MIG.
- L1: 16 KB I$ + 8 KB D$, direct-mapped BRAM caches with 32 B lines. The D$ is write-through with write-combining.

![comparison](../images/cache_vs_nocache.png)

| Metric | No cache | With L1 cache | Gain |
|---|---|---|---|
| **Benchmarks** | | | |
| CoreMark (iter/s @ 80 MHz) | 4.26 | **115.6** | **27.2×** |
| CoreMark / MHz | 0.053 | **1.445** | 27.2× |
| CoreMark CPI | 60.0 | **2.21** | |
| Dhrystone (DMIPS @ 80 MHz) | 1.20 | **30.05** | **25.0×** |
| DMIPS / MHz | 0.015 | **0.376** | 25.0× |
| Dhrystone CPI | 69.6 | **2.79** | |
| **Instruction cost (cycles)** | | | |
| nop / add | 48 | **1.28** | 37× |
| compressed (RVC) add | 24 | **1.18** | 20× |
| load (lw) | 96 | **3.29** | 29× |
| store (sw) | 96 | **2.30** | 42× |
| taken branch | 144 | **5.34** | 27× |
| mul | 48 | **3.29** | 15× |
| fadd.s / fmul.s | 48 | **9.07** | 5.3× |
| **Stress test (cycles)** | | | |
| 1 MB DDR2 memory test | 3296 M (41 s) | **137 M (1.7 s)** | 24× |
| random FPU kernel (fpu_norm) | 16.2 M | **0.89 M** | 18× |
| random ALU kernel (alu_a) | 14.3 M | **0.92 M** | 16× |
| Result (all stress sections) | PASS | **PASS** | |
| **Hardware** | | | |
| Cache | none | **16 KB I$ + 8 KB D$** | |
| Slice LUTs | ~30 k | **35.2 k** | +5 k |
| Flip-flops | ~27 k | **29.8 k** | +3 k |
| Block RAM (RAMB36) | 2 | **8** | +6 |
| Timing @ 80 MHz (WNS / WHS) | +0.027 / +0.008 ns | **0.000 / +0.017 ns** | met |

Sources:
- No-cache figures: `bench_nexys/BOARD_RESULTS.md` and `board_log.txt`.
- L1 figures: `BOARD_RESULTS_L1.md`, from the 18-11-2026 board run.

The no-cache LUT and FF counts are the approximate core-size figures from the poster. All functional tests pass in both builds.
