# ALPANA32_L1: board test plan (Nexys 4 DDR, 80 MHz, I$ 16 KB + D$ 8 KB)

These are the same `alpana_bench` programs as the no-cache board run in `bench_nexys/`, plus `l1test.elf`, a new cache-specific test. They are built for the board: CPU_HZ = 80 MHz, UART 115200 8N1.
The iteration counts are raised so each benchmark runs ≥ 10 s on the faster core.

| ELF | What it checks | Build settings | Expected run time |
|---|---|---|---|
| `l1test.elf` | **cache:** self-modifying code + `fence.i` (DDR2 and boot RAM), byte/half/word integrity and set aliasing over 64 KB, write-combining → evict → re-read, AMO and LR/SC on cached lines, hit/miss latency and bandwidth | – | ~5 s |
| `perf.elf` | per-instruction latency/throughput, memory system, trap latency, 4 kernels | – | ~1 s |
| `dhry.elf` | Dhrystone 2.1 + self-check | 500 000 runs | ~10 s |
| `coremark.elf` | CoreMark 1.0 + CRC validation | 2 000 iterations | ~17 s |
| `stress.elf` | random ISA kernels vs host golden, 1 MB DDR2 March C-, AMO/CSR, interrupt storm, 10-round soak | 10 rounds, 1 MB | ~1–2 min |

## 1. Program the FPGA
Vivado → Open Hardware Manager → Program Device. Use this bitstream:
`hw/vivado/ALPANA_SOC.runs/impl_1/fpga_top.bit` (built with `hw/scripts/create_project.tcl`)

Use the bitstream from the run with WNS ≥ 0 and the XADC / DRC fixes.

## 2. Run each program (WSL, same flow as before)
```bash
source ~/alpana-sdk/alpana_tools/env.sh
alpana-ocd                                   # terminal 1  (OpenOCD, needs usbipd attach first)
alpana-uart                                  # terminal 2  (115200 console)
cd <repo>/sdk/software/alpana_bench/build_board   # ELFs built with Makefile.l1 (see below)
riscv64-unknown-elf-gdb -q -x run.gdb l1test.elf     # terminal 3, then perf / dhry / coremark / stress
```
Use whichever GDB you used before; `alpana-run <elf>` does the same thing. After each program prints its `RESULT:` line it parks in boot RAM, so the next `gdb -x run.gdb <elf>` can halt it and load the next program. Press Ctrl-C then `quit` in GDB between programs.

Save the whole UART output to `bench/board_log_L1.txt`. For example, `alpana-uart | tee board_log_L1.txt`, or copy it from the terminal.

## 3. Pass criteria
- Every program ends with `RESULT: PASS`.
- `l1test`: 0 errors in sections [1]–[4].
- `stress`: [A] 6/6 `ok`; [B] 0 errors; [C] 0 errors; [D] and [E] 0 mismatches over all 10 rounds.
- `dhry`: "Dhrystone self-check: PASS". `coremark`: "CRC validation: PASS" plus "Correct operation validated".

**If anything fails, stop and send the log.** The failure point tells which part is at fault:
- l1test [1]: I$ coherence
- [2]/[3]: D$ or the write queue
- [4]: AMOs
- stress [B]: the DDR2 path under bursts

## 4. Expected numbers (RTL simulation of this exact RTL; board should be within a few %)

| Metric | Board, no cache (`bench_nexys`) | **Expected with L1** | Speed-up |
|---|---|---|---|
| CoreMark/MHz | 0.0532 | **≈ 1.44** | ≈ 27× |
| CoreMark iter/s | 4.26 | **≈ 115** | |
| CoreMark CPI | 60.0 | **≈ 2.2** | |
| DMIPS/MHz | 0.015 | **≈ 0.37** | ≈ 25× |
| DMIPS | 1.20 | **≈ 30** | |
| Dhrystone CPI | 69.6 | **≈ 2.8** | |
| perf whole-suite CPI | 55.0 | **≈ 2.8** | |
| nop / add (cycles) | 48 | **1.3** | |
| lw / sw | 96 / 96 | **3.3 / 2.3** | |
| taken branch | 144 | **5.3** | |

l1test [5] in simulation, with a DDR2 model of 40-cycle latency. On the board, only the "miss" lines should differ:

| l1test [5] | Sim |
|---|---|
| tight loop CPI | 2.00 |
| load-to-load, 4 KB (hit) | 11.0 cycles per chase step (5 instructions) |
| load-to-load, 1 MB (miss) | 57 cycles per step: this is the real DDR2 miss cost, so expect ~55–65 on the board |
| seq. read 4 KB (hit) / 256 KB (miss) | 0.84 / 0.36 B/cycle |
| seq. write 4 KB / 256 KB | 0.91 / 0.91 B/cycle |

## 5. Results (fill in)
| Metric | Board L1 result |
|---|---|
| l1test | |
| perf whole-suite CPI | |
| DMIPS / DMIPS/MHz | |
| CoreMark iter/s / CoreMark/MHz | |
| stress | |
| load-to-load 1 MB (DDR2 miss latency) | |

## Source
The `src/` folder holds the benchmark sources. `l1test.c` is new; the rest is unchanged `alpana_bench`. Rebuild with:
```bash
make -f Makefile.l1 CROSS=riscv64-unknown-elf- OUT=build_board DHRY_RUNS=500000 CM_ITER=2000 \
     STRESS_ROUNDS=10 MEMTEST_KB=1024 build_board/{perf,dhry,coremark,stress,l1test}.elf
```
