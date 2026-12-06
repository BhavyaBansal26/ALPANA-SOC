# ALPANA32_L1: board results (Nexys 4 DDR, xc7a100t, 80 MHz)

**Configuration**
- Core: Shakti E-class, 4-stage, RV32IMAFC + single-precision FPU.
- Caches: **16 KB I-cache + 8 KB D-cache** (BRAM, direct-mapped, 32 B lines). The D-cache is write-through with a 4-line write-combining queue.
- Memory: 128 MB DDR2 through the MIG, AXI4 and an async clock converter.
- Implementation:
  - WNS 0.000 ns, WHS +0.017 ns, timing met.
  - 35.2 k LUT, 29.8 k FF, 8 RAMB36, 6 DSP.
- Bitstream: `hw/vivado/ALPANA_SOC.runs/impl_1/fpga_top.bit` (from `hw/scripts/create_project.tcl`). It includes the debugger-resume fix and the XADC/DRC fixes.

## Functional verification: ALL PASS
| Test | Result |
|---|---|
| l1test [1] I$ coherence: self-modifying code in DDR2 + boot RAM, 800 calls | 0 errors |
| l1test [2] D$ integrity: byte/half/word + set aliasing over 64 KB | 0 errors |
| l1test [3] write-combining: scattered stores, evict, re-read from DDR2 | 0 errors |
| l1test [4] amoadd + LR/SC on a cached word (1000×) | 0 errors |
| perf suite (instruction timing, memory, traps, 4 kernels, all checksums) | PASS |
| Dhrystone 2.1 (500 000 runs) | PASS, all variables match |
| CoreMark 1.0 (2000 iterations, 17 s) | PASS, CRCs validated, "Correct operation validated" |
| Stress [A] random ALU/FPU/control kernels vs host golden | 6/6 match |
| Stress [B] DDR2 March C-, address-in-address, byte/half lanes, 1 MB | 0 errors |
| Stress [C] AMO / LR/SC / CSRs | 0 errors |
| Stress [D] interrupt storm | 0 mismatches |
| Stress [E] 10-round soak under interrupt load | 10/10 clean |
| OpenOCD load / halt / resume | works; the resume bug found during bring-up is fixed |

## Performance: no cache vs. L1 cache (same board, same benchmark sources)
| Metric | No cache (`bench_nexys`) | **ALPANA32_L1** | Gain |
|---|---|---|---|
| CoreMark / MHz | 0.0532 | **1.4454** | **27.2×** |
| CoreMark (iter/s @ 80 MHz) | 4.256 | **115.63** | 27.2× |
| CoreMark CPI | 59.99 | **2.208** | |
| DMIPS / MHz | 0.015 | **0.3756** | **25.0×** |
| DMIPS @ 80 MHz | 1.20 | **30.05** | 25.0× |
| Dhrystone CPI | 69.6 | **2.785** | |
| Stress [B] 1 MB memory test | 3296 Mcycles | **137 Mcycles** | 24.1× |
| Stress [A] `fpu_norm` kernel | 16.16 Mcycles | **0.89 Mcycles** | 18.1× |

### Instruction cost (perf suite, cycles)
| | No cache | L1 |
|---|---|---|
| nop / add | 48 | **1.28 / 1.36** |
| RVC add | 24 | **1.18** |
| lw (throughput / load-to-use) | 96 | **3.29 / 3.22** |
| sw | 96 | **2.30** |
| taken branch / jal | 144 | **5.34 / 5.36** |
| mul | 48 | **3.29** |
| fadd.s / fmul.s | 48 | **9.07** |
| fdiv.s / fsqrt.s | – | **19.0 / 30.0** |
| amoadd.w | – | 84.8 (drains the write queue + DDR2 read/write) |
| ecall round trip / SW interrupt entry | – | 158 / 29.4 |

### Memory system (l1test [5] and perf [2])
| | Board |
|---|---|
| load-to-load, 4 KB (D$ hit) | 11.0 cycles per chase step (5 instructions) |
| load-to-load, 1 MB (D$ miss) | 61.4 cycles: **DDR2 miss penalty ≈ 50 cycles ≈ 630 ns** |
| random pointer chase, 32 KB (perf) | 48.5 cycles = 606 ns |
| sequential read: 4 KB (hit) / 256 KB (miss) | 0.820 / 0.333 B/cycle (65.6 / 26.6 MB/s) |
| sequential write (write-combining) | 0.875 B/cycle = 70 MB/s |

### Application kernels (perf [4])
| Kernel | CPI | MIPS | Note |
|---|---|---|---|
| int matmul 16×16 | 2.638 | 30.3 | |
| shell sort 1024 | 2.027 | 39.5 | |
| crc32 8 KB | 1.558 | 51.4 | |
| fp32 matmul 16×16 | 4.221 | 19.0 | 4.36 MFLOPS |
| **total** | **1.867** | **42.9** | |

**Note on "perf whole suite CPI 6.63":** this figure includes the time the core spends waiting on the 115 200-baud UART while printing (~7 000 cycles per character). In the no-cache build that wait was hidden behind 48-cycle fetches. Use the kernel total (1.867) or CoreMark/Dhrystone for comparisons.

## Board vs. RTL simulation (same RTL, Verilator full-SoC model)
| Metric | Simulation | Board | Difference |
|---|---|---|---|
| CoreMark / MHz | 1.4469 | 1.4454 | −0.1 % |
| DMIPS / MHz | 0.3734 | 0.3756 | +0.6 % (500 000 vs 300 runs) |
| Kernel total CPI | 1.859 | 1.867 | +0.4 % |
| D$ hit chase | 11.01 | 11.00 | 0 % |
| D$ miss chase | 57.0 | 61.4 | +8 % (real DDR2 latency is ~4 cycles above the model) |

The simulator predicts the board to within 1 % on every cache-resident workload, so it can be used for the next architecture steps.

## Against the Arm Cortex-M3 (DesignStart FPGA, Arty A7, 50 MHz, zero-wait BRAM; Arm's published figures)
| | Cortex-M3 | ALPANA32_L1 | ALPANA / M3 |
|---|---|---|---|
| DMIPS/MHz | 1.25 | 0.376 | 30 % |
| CoreMark/MHz | 3.45 | 1.445 | 42 % |
| DMIPS at the FPGA clock | 62.5 @ 50 MHz | 30.1 @ 80 MHz | 48 % |
| CoreMark at the FPGA clock | ~172 @ 50 MHz | 115.6 @ 80 MHz | **67 %** |
| Hardware FPU | no | **yes** (fadd/fmul 9 cycles, 4.4 MFLOPS matmul) | |

The memory system is no longer the bottleneck. The remaining gap is in the pipeline:
- Taken branch: 5.3 cycles.
- Load: 3.2 cycles.
- mul: 3.3 cycles.

Next steps, in order of payoff:
1. Branch prediction in stage 0 (BTB + 2-bit counters).
2. Send the load address to the D$ one cycle earlier.
3. A single-cycle DSP multiply path.
