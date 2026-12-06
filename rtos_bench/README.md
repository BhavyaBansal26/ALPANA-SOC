# RTOS_BENCH: FreeRTOS + FPU + memory workload, cross-core comparison

The same C workload runs on every core. It uses FreeRTOS (kernel bundled in `src/freertos/`, MIT licence)
and is checked bit-exact against an IEEE-754 reference computed on the host.

| Task | Prio | Period | What it does | What it stresses |
|---|---|---|---|---|
| A `ctrl` | 4 | every tick (1 kHz) or 4 ticks (250 Hz) | synthetic IMU, quaternion AHRS, 6-state Kalman filter (6x6 matrices, 3x3 inverse), 3 PIDs, quad mixer | FPU, hard real-time deadline, jitter |
| D `telem` | 3 | 250 ms | UART status line (formats floats) | UART, preemption |
| B `dsp` | 1 | background, time-sliced with C | 1024-pt complex FFT + power spectrum + 64x64 float matmul (48 KB working set) | FPU + D-cache misses |
| C `mem` | 1 | background, time-sliced with B | 256 KB copy + CRC32 + compare inside a 1 MB DDR2 pool | memory system, write path |
| R `report` | 5 | once | stops the run after N control periods, prints the statistics | |

B and C share one priority, so the kernel switches between them every tick. That keeps FPU-context
save/restore and cache thrashing inside the measurement. On cores with an FPU, `configENABLE_FPU=1`
saves f0-f31 + fcsr on every context switch.

Every run prints:
- **Phase 1 (no RTOS):** the cost of one job of each kernel.
- **Phase 2 (FreeRTOS):** deadline misses, execution time, period jitter, CPU load, background
  throughput and run-time share per task.
- `RESULT: PASS` only if every checksum matches the IEEE-754 reference.

## Run on the board (Nexys 4 DDR, WSL, same flow as the other benchmarks)

```bash
source ~/alpana-sdk/alpana_tools/env.sh
alpana-ocd                 # terminal 1
alpana-uart                # terminal 2  (115200; copy the output into results/board_*.log)
cd <repo>/rtos_bench/elf     # build the ELFs first (see Rebuild below)
alpana-run rtos_alpana_1k.elf      # terminal 3, then the next ELF
```

| ELF | Bitstream | Run time |
|---|---|---|
| `rtos_alpana_1k.elf` | ALPANA_SOC v1.0 (80 MHz) | ~6 s |
| `rtos_alpana_250.elf` | ALPANA_SOC v1.0 | ~9 s |
| `rtos_stock_250.elf` | STOCK_E32 (50 MHz), see the STOCK_E32 Vivado project (stock 3-stage core in the same SoC; not in this repo) | ~2-3 min (very slow core) |
| `rtos_stock_2hz.elf` | STOCK_E32 | ~2 min (100 Hz tick, 2 Hz control loop: the rate the stock core can sustain) |

## Rebuild

```bash
cd src/alpana && make -B CTRL_PERIOD=1 RUN_TICKS=5000 OUT=../../elf NAME=rtos_alpana_1k        # ALPANA
make -B CTRL_PERIOD=4 RUN_TICKS=2000 OUT=../../elf NAME=rtos_alpana_250
make -B ARCH=rv32imac ABI=ilp32 CPU_HZ=50000000 BAUD_DIV=27 CTRL_PERIOD=4 RUN_TICKS=40 \
     OUT=../../elf NAME=rtos_stock_250 PLAT_DEFS="-DSTOCK_E -DPH1_CTRL=20 -DPH1_DSP=1 -DPH1_MEM=1"   # stock E
cd ../m3 && make CTRL_PERIOD=4 && make run CTRL_PERIOD=4                                          # Cortex-M3 in QEMU
cd ../host && gcc -O2 -ffp-contract=off -fno-math-errno gen_golden.c ../common/kernels.c -o g && ./g > ../common/golden.h
```

Knobs:
- `CTRL_PERIOD`: ticks per control period.
- `RUN_TICKS`: number of control periods.
- `TICK_HZ`: FreeRTOS tick rate.
- `PH1_CTRL`, `PH1_DSP`, `PH1_MEM`: phase-1 repetitions.
- `SMOKE`: scheduler-only test.
- Simulation builds use `BAUD_DIV=1` (the testbench UART runs at 16 clocks per bit).
