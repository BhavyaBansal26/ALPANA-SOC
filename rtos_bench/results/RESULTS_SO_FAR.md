# Results so far (19 Nov 2026)

Sources:
- ALPANA32_L1 and stock E-class: Verilator full-SoC RTL simulation (DDR2 model, 48-cycle latency). Last board
  check: sim was within 1 % of the board on CoreMark/Dhrystone.
- Cortex-M3: QEMU instruction counts, timed as 1 instruction = 1 cycle at 62.5 MHz. This model reproduces
  Arm's 3.34 CoreMark/MHz within 1.5 %, and assumes zero-wait memory for the whole 1.2 MB data set.

## Phase 1: one job, no RTOS

| | ALPANA32_L1, 80 MHz, HW FPU, 16K/8K L1 | Cortex-M3 model, 62.5 MHz, soft-float, ideal memory | Stock Shakti E, 50 MHz, soft-float, no cache |
|---|---|---|---|
| ctrl step (Kalman + AHRS + PID) | 48,246 cycles = **603 us** (max 1658 Hz) | 85,255 instr = 1364 us (max 733 Hz) | 12.41 M cycles = **248 ms** (max 4 Hz) |
| dsp job (FFT 1024 + 64x64 matmul) | 23.7 M cycles = 297 ms | 23.7 M instr = 379 ms | board run pending |
| mem job (256 KB copy + CRC + compare) | 14.9 M cycles = 186 ms (1.35 MB/s) | 2.59 M instr = 41 ms (6.0 MB/s, ideal memory) | board run pending |
| bit-exact vs IEEE-754 reference | yes | yes | yes (first 3 steps) |

## Phase 2: FreeRTOS, 1 kHz control loop

| | ALPANA32_L1 | Cortex-M3 model | Stock E |
|---|---|---|---|
| deadline misses | **0 / 50** | 1999 / 2000 | cannot run a 1 kHz tick (tick ISR alone is ~0.3-0.6 ms at CPI ~100) |
| ctrl exec avg / max | 623 / 637 us | 1369 / 1380 us | - |
| period jitter | **16 us** | 384 us (overrun) | - |
| CPU load of the control task | 63 % | 99.7 % (B, C, D starve) | - |

## Phase 2: FreeRTOS, 250 Hz control loop

| | ALPANA32_L1 | Cortex-M3 model | Stock E |
|---|---|---|---|
| deadline misses | board run pending | 0 / 2000, jitter 0.6 us, CPU 34 % | misses every period (248 ms job vs 4 ms period) |
| dsp jobs/s, mem jobs/s | board run pending | 0.75 /s, 7.88 /s | |

## Notes

- The workload is 34 KB of code and 1.2 MB of data. That code is 2x the I$, and the data is far beyond any
  M3 microcontroller's SRAM (20-64 KB typical), so the M3 column is an idealized upper bound.
- ALPANA's dsp/mem jobs are DDR2-miss bound: the 64x64 matmul walks B by column (48 KB working set vs 8 KB
  D$) and the mem job streams 1 MB. A blocked matmul and a larger D$ are the obvious fixes.
