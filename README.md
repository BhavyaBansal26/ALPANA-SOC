# ALPANA-SOC

**ALPANA_SOC** is a RISC-V SoC built from the Shakti E-class core. It runs on the Digilent **Nexys 4 DDR** (Artix-7 xc7a100t), and comes with the **ALPANA SDK**.

**v1.0** adds tightly coupled **L1 caches** (16 KB I$ + 8 KB D$): **27× CoreMark** and **25× DMIPS** over v0, measured on the board.

| | |
|---|---|
| Core | Shakti E-class, extended to **4 pipeline stages**, **RV32IMAFC** with a single-precision **FPU** |
| Caches (v1.0) | **16 KB I$** (1 fetch/cycle on a hit, critical-word-first refill) + **8 KB D$** (write-through, 4-line write-combining queue), direct-mapped, 32 B lines, BRAM |
| Clock | **80 MHz** (timing met: WNS 0.000 ns, WHS +0.017 ns) |
| Memory | **128 MB DDR2** (Xilinx MIG, AXI4) + 8 KB on-chip boot RAM |
| Peripherals | UART ×3, SPI ×2 (QSPI flash, SPI1), I2C ×2, PWM ×6, 32 GPIO, pin-mux, CLINT, PLIC |
| Debug | RISC-V debug 0.13 over the board's USB-JTAG (BSCANE2), OpenOCD + GDB |
| SDK | fork of shakti-sdk: `TARGET=alpana`, FPU on, ALPANA drivers (board, SPI1, servo/PWM), examples, benchmarks |
| Resources | 35.2 k LUT, 29.8 k FF, 8 RAMB36, 6 DSP |

![poster](docs/images/ALPANA_SOC_V1.0_poster.png)

## Results (board, Nexys 4 DDR, 80 MHz)
| Benchmark | v0 (no cache) | **v1.0 (L1 caches)** | Gain |
|---|---|---|---|
| CoreMark | 4.26 iter/s (0.053 /MHz) | **115.6 iter/s (1.445 /MHz)** | **27.2×** |
| Dhrystone | 1.20 DMIPS (0.015 /MHz) | **30.05 DMIPS (0.376 /MHz)** | **25.0×** |
| 1 MB DDR2 memory test | 3296 M cycles | **137 M cycles** | 24× |
| Store (sw) | 96 cycles | **2.30 cycles** | 42× |
| Stress tests (ISA kernels vs host golden, March C-, AMO/LR-SC, interrupt storm, 10-round soak) | pass | **pass** | |
| Cache tests (`l1test`: self-modifying code, byte/half/word aliasing, write-combining, atomics) | – | **0 errors** | |

The Verilator full-SoC model predicts the board within 1 % on cache-resident workloads.
Details: [board results](docs/results/BOARD_RESULTS_L1.md) · [cache vs no cache](docs/results/CACHE_VS_NOCACHE.md) · [cache design](hw/cache/ALPANA_L1_Cache.md).

![cache vs no cache](docs/images/cache_vs_nocache.png)

## Repository layout
```
hw/
  rtl/soc/          Bluespec-generated Verilog of the SoC + core (54 files)
                    alpana_l1.v = the L1 caches (new in v1.0); mkeclass/mkriscv/mkstage0 patched
  rtl/top/          fpga_top.v, alpana_xadc_temp.v (MIG temperature), multiplier_rtl.v (optional)
  mem/boot.mem      boot ROM image (0x1000)
  ip/               Xilinx IP configs: clk_wiz_0, mig_7series_0 (+ mig_a.prj), axi_clock_converter_0, multiplier
  constraints/      constraints.xdc (pins + timing), alpana32_l1_timing.xdc (CDC / false paths)
  scripts/          create_project.tcl : rebuilds the Vivado project
  cache/            L1 cache design guide, patch scripts, BSV fetch-stage fix, Verilator testbench
  ddr2/             DDR2/MIG integration notes
sdk/                ALPANA SDK (software, drivers, examples, benchmarks incl. l1test, tools, docs)
rtos_bench/         FreeRTOS + FPU + memory workload, cross-core comparison (ALPANA, stock E-class, Cortex-M3)
docs/               pinout, results, images, project brief
```

## Quick start
1. **Hardware (Vivado 2025.2):**
   ```
   cd hw/scripts
   vivado -mode batch -source create_project.tcl
   ```
   Then open `hw/vivado/ALPANA_SOC.xpr`, generate the bitstream and program the board. Details: [`sdk/doc/ALPANA_Setup_Guide.md`](sdk/doc/ALPANA_Setup_Guide.md), Part A.
2. **Software (WSL Ubuntu 20.04 + shakti-tools):** see the setup guide, Parts B–C, then:
   ```bash
   cp -r sdk ~/alpana-sdk && source ~/alpana-sdk/alpana_tools/env.sh
   cd ~/alpana-sdk && make software PROGRAM=alpana_hello
   alpana-ocd            # terminal 1
   alpana-uart           # terminal 2
   alpana-run software/examples/alpana_applns/alpana_hello/output/alpana_hello.shakti   # terminal 3
   ```
3. **Benchmarks:** `sdk/software/alpana_bench` (`make -f Makefile.l1 ...` builds `l1test`, perf, Dhrystone, CoreMark, stress). Test plan: [`docs/results/BOARD_TEST_PLAN_L1.md`](docs/results/BOARD_TEST_PLAN_L1.md).

## Documentation
| Document | Contents |
|---|---|
| [Setup guide](sdk/doc/ALPANA_Setup_Guide.md) | tools to install, the Verilog file list, IP settings, Vivado build, SDK install, first run |
| [SDK guide](sdk/doc/ALPANA_SDK_Guide.md) | memory map, build system, drivers, examples, performance, troubleshooting |
| [Pinout](sdk/doc/ALPANA_SOC_Pinout.md) | every Pmod / on-board pin and the pin-mux register |
| [L1 cache design](hw/cache/ALPANA_L1_Cache.md) | cache architecture, integration, verification, debugger-resume fix |
| [Board results v1.0](docs/results/BOARD_RESULTS_L1.md) | functional tests and benchmarks with the caches |
| [Cache vs no cache](docs/results/CACHE_VS_NOCACHE.md) | v0 vs v1.0 on the board |
| [Board results v0](docs/results/BOARD_RESULTS.md) | the original no-cache board results |
| [Performance report](docs/results/alpana_perf_report.md) | 3-stage vs 4-stage + FPU (RTL simulation) |
| [RTOS benchmark](rtos_bench/README.md) | FreeRTOS control + DSP + memory workload, IEEE-754 bit-exact checks |
| [Lane detection demo](sdk/software/examples/alpana_applns/esp32cam_lane/README.md) | ESP32-CAM → SPI → ALPANA lane detection → servo |

![pinout](docs/images/ALPANA_SOC_pinout.png)

## Demo: lane detection on ALPANA
An ESP32-CAM streams frames over SPI. ALPANA finds the lanes in C (using the FPU), drives a steering servo with PWM, and streams the video and overlay to the PC. No co-processor and no AI library: about 34 k instructions per frame, **1.3 ms per frame** on v1.0.

![lane before/after](docs/images/lane_before_after.png)

## Changelog
**v1.0**
- L1 caches (`hw/rtl/soc/alpana_l1.v`): 16 KB I$ + 8 KB D$, write-combining queue (the AXI fabric allows one outstanding write), critical-word-first refill, I$ snoop-invalidate for self-modifying code, caches kept coherent across debug halt/resume.
- Fetch-stage flush fix in `mkstage0` (a latent bug exposed by 1-cycle fetch; BSV patch in `hw/cache/bsv/`).
- DRC/methodology clean-up: XADC temperature for the MIG, `ASYNC_REG` on the reset synchroniser, PWM CDC false paths; timing met at 80 MHz.
- `l1test` cache test, FreeRTOS cross-core benchmark (`rtos_bench/`), lane demo: on-screen caption and servo direction option.

**v0**
- 4-stage pipeline + single-precision FPU, DDR2 at 80 MHz, ALPANA SDK, lane-detection demo.

## Acknowledgements
Special thanks to:

- **Thapar Institute of Engineering and Technology (TIET), Patiala**, where this work was carried out
- **Dr. Padmakumar Nair**, Vice-Chancellor, TIET
- **Dr. Ajay Batish**, Pro-Vice-Chancellor, TIET
- **Department of Electronics and Communication Engineering (DECE), TIET**, for the lab, the FPGA hardware and the tools
- **Dr. Anil Singh Rawat**, Associate Professor@DECE, TIET, for guidance and support
- **Dr. Manu Bansal**, Associate Professor@DECE, TIET, for guidance and support

## Credits and licenses
| Part | Origin | License |
|---|---|---|
| `hw/rtl/soc/*` (E-class core, SoC, peripherals) | [Shakti project, IIT Madras](https://shakti.org.in), modified for ALPANA (4-stage, FPU, L1-cache integration, fetch-stage fix, timing fixes) | BSD-3-Clause, see [`hw/LICENSE-SHAKTI-ECLASS`](hw/LICENSE-SHAKTI-ECLASS) |
| `hw/rtl/soc/` Bluespec library modules (`FIFO*.v`, `Sync*.v`, …) | Bluespec Inc. / B-Lang `bsc` | BSD-3-Clause (as distributed with bsc) |
| `sdk/` | fork of shakti-sdk (IIT Madras) | GPL-3.0, see [`sdk/LICENSE`](sdk/LICENSE) |
| `rtos_bench/src/freertos/` | [FreeRTOS-Kernel](https://github.com/FreeRTOS/FreeRTOS-Kernel) (subset) | MIT, see `rtos_bench/src/freertos/LICENSE.md` |
| `hw/rtl/soc/alpana_l1.v`, `hw/cache/`, `rtos_bench/` (except FreeRTOS) | Bhavya Bansal | MTECH VLSI |
| `hw/ip/*.xci` | Xilinx/AMD IP configurations only (no IP source) | regenerate in Vivado under the AMD license |
| ALPANA additions (top level, drivers, examples, docs) | Bhavya Bansal | MTECH VLSI  |
