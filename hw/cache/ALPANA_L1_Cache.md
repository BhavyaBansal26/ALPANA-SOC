# ALPANA32 L1 caches: 16 KB I$ in stage 0 + 8 KB D$ (BRAM)

## 1. Results (full-SoC RTL simulation, Verilator)

The simulation runs the exact board RTL (`mkSoc_e32`, all 53 files) against an AXI DDR model. The model's read latency is 40 cycles; at that latency the uncached core reproduces the board numbers to within about 10 %.

| Benchmark (80 MHz) | Board today (no cache) | Sim, no cache | **Sim, with L1** | Gain vs board |
|---|---|---|---|---|
| CoreMark/MHz | 0.053 | 0.058 | **1.447** | **27×** |
| CoreMark (iter/s) | 4.26 | 4.65 | **115.8** | |
| CoreMark CPI | ~60 | 54.9 | **2.21** | |
| DMIPS/MHz | 0.015 | 0.017 | **0.373** | **25×** |
| DMIPS | 1.20 | 1.36 | **29.9** | |
| Dhrystone CPI | 69.6 | 61.5 | **2.80** | |

* **Latency sensitivity:** raising the DDR latency from 40 to 48 cycles changes CoreMark by 0.2 % (1.4446) and DMIPS by 0.05 % (0.3732). Hit rates are high enough that board results should track these numbers.
* **Hit statistics (CoreMark):**
  * I$: 429 k hits, 264 misses (99.94 %).
  * D$ loads: 58 k hits, 136 misses.

### Instruction costs (perf suite, cycles; "no cache" = same sim without L1, so every fetch pays the DDR latency)

| | No cache | L1 |
|---|---|---|
| nop / add | 44 | **1.26 / 1.33** |
| lw (throughput / load-to-use) | 88 / 88 | **3.27 / 3.18** |
| sw | 86 | **2.28** |
| taken branch / jal | 132 | **5.3** |
| mul | 44 | **3.2** |
| fadd / fmul | 44 | **9.0** |

Kernels:
* int matmul: CPI 2.62
* shell sort: CPI 2.01
* crc32: CPI 1.56
* fp32 matmul: 4.36 MFLOPS

### Against the Cortex-M3

The figures for Arm's DesignStart M3 on an Arty A7 are 50 MHz with zero-wait BRAM: 1.25 DMIPS/MHz and 3.45 CoreMark/MHz (Arm's published numbers, built with the Arm compiler). That works out to about 62 DMIPS and 172 CoreMark.

ALPANA32 with the L1 caches, at 80 MHz, reaches **116 CoreMark (67 % of the M3) and 30 DMIPS (48 %)**. The cache has removed the memory bottleneck. What remains is in the core pipeline, not in the memory system:

* **Taken branch ≈ 5 cycles.** The causes are the registered redirect, the stage-0 response FIFO and the stage-1/2 refill.
* **Load ≈ 3 cycles.** The address comes out of stage 2 already registered.
* **mul ≈ 3 cycles.**

Section 6 lists the next steps.

### Verification (all PASS)

* `stress`:
  * Random ISA kernels against host-golden checksums.
  * March C- memory test with byte and halfword lanes.
  * AMO, LR/SC and CSR tests.
  * Interrupt storm (~900 timer interrupts).
  * Soak test.
* `perf`, `dhry` (self-check) and `coremark` (CRC validation).
* A simulation-only checker in `tb_top.v` (`+define+L1_CHECK`). It compares every DDR fetch and every DDR load response against a shadow memory. No mismatches were found.

## 2. What was built

```
            stage0 (fetch)                         stage2/3 (memory)
inst_request ─┐  ┌─ inst_response        memory_request ─┐  ┌─ memory_response
              ▼  │                                        ▼  │
        ┌──────────────────────────── alpana_l1 ─────────────────────────────┐
        │ I$ 16 KB direct-mapped, 32 B lines   D$ 8 KB direct-mapped, 32 B     │
        │  data 4 x RAMB36, tags LUTRAM         data 2 x RAMB36 (byte WE)      │
        │  1 fetch/cycle on hits                write-through, no-allocate     │
        │  WRAP critical-word-first refill      4-line write-combining queue   │
        │  redirect read hint                   1-cycle posted stores          │
        └───────────────┬──────────────────────────────┬──────────────────────┘
                   master_i (AR/R)               master_d (AR/R/AW/W/B)
                        └──────────── AXI4 fabric ──────┘ → DDR2 MIG / boot RAM / peripherals
```

### Address classes

| Region | I$ | D$ | Refill |
|---|---|---|---|
| DDR2 `0x8000_0000–0x87FF_FFFF` | cached | cached | one 8-beat WRAP burst, critical word first and forwarded |
| Boot RAM `0x1000–0x2FFF` | cached | cached | 8 single beats (the boot RAM slave has no bursts) |
| Everything else (UART, SPI, CLINT, …) | uncached | uncached, strongly ordered | single beat |

ALPANA_FAST code and data in the boot RAM therefore work as before, and are now cached too.

### I-cache details

* **Read path:** the cache "peeks" the stage-0 request (`addr`, `epoch`) and reads the BRAM speculatively.
  * On a hit it performs `inst_request.get` and `inst_response.put` in the same cycle, and immediately reads the next word.
* **Stalled heads:** a request is only dequeued when it is answered. A flush therefore just replaces the head, and wrong-path misses are not started while a redirect is pending.
* **Redirect hint:** the registered stage-2 redirect (`rg_redir_pc`) is exported from `mkriscv_e32`. The I$ reads the branch target one cycle before it reaches the head.

### D-cache details

* **Loads:** taken in cycle t, answered in t+1 on a hit.
* **Misses:** the critical word is forwarded as soon as it arrives.
* **Cacheable stores:** taken, queued and answered in the same cycle. The tag check uses the distributed RAM; the data BRAM is updated one cycle later on a hit.
* **Write queue:**
  * DDR stores to the same line merge into the youngest unsent entry and leave as one INCR burst covering the written words.
  * The SoC fabric allows only one outstanding write per master (`FIFO1` routing), so merging is what makes stores cheap: `sw` dropped from 26 to 2.3 cycles.
* **AMOs and uncached accesses:** the queue drains first, then the access runs as a single beat (read, then write, for AMOs).

### Coherence and ordering

* Core stores and AMOs snoop-invalidate the matching I$ line. Tags are checked, so data stores do not evict code.
* An I$ or D$ refill of a line waits until all queued writes to that line have their B response. This makes `fence.i` and self-modifying code correct.
* Uncached loads and stores wait for the whole queue to drain.
* Both caches are invalidated while the hart is halted, so `alpana-run` / OpenOCD program loads (which go through the debug AXI master) are always seen after resume.

## 3. Core bug found (fixed)

Running at 1 instruction per cycle exposed a latent **stage-0 bug** in the 4-stage core.

* **Sequence:**
  1. A flush happens while stage 0 holds a pending `CheckPrev` (the upper half-word of a 32-bit instruction that straddles two words).
  2. The flush target is half-word aligned, and its first parcel is compressed.
  3. The stale half-word is then glued to the next word, so a garbage instruction is decoded.
* **Observed effect:** at `__udivdi3+2`, `832e` + stale `d863` became `bge … → 0x80008504`.
* **Why it was hidden before:** with ≥ 2-cycle fetch latency, some wrong-path response always arrived after the flush and reset the state. It could still hit the uncached board design in rare timing.

**Fix** (`bsv/stage0_flush_fix.patch`, generated-Verilog version in `rtl/mkstage0_e32.v`): `ma_flush` now sets `rg_action <= None` and clears `ff_memory_response`. Everything in that FIFO is stale after a flush, and clearing it also saves 2 cycles per taken branch.

## 4. Files

| File | What |
|---|---|
| `rtl/alpana_l1.v` | the cache, about 700 lines of Verilog-2001 (new file) |
| `rtl/mkeclass_e32.v` | the fetch/memory AXI transactors are disconnected; `alpana_l1` drives `master_i` / `master_d` |
| `rtl/mkriscv_e32.v` | adds 2 outputs, `mv_redir_valid` and `mv_redir_pc` (I$ read hint) |
| `rtl/mkstage0_e32.v` | the stage-0 flush fix |
| `scripts/apply_l1.sh` + `patch_*.py` | regenerate the 3 patched files from any `verilog_soc_e32` directory |
| `bsv/stage0_flush_fix.patch` | the same fix in the BSV source (`bsv/core/stage0.bsv`) |
| `sim/` | Verilator full-SoC testbench, DDR model (`+lat=N`, `+wlat=N`), build and run scripts |
| `results/` | logs of every run quoted above, plus a Yosys resource estimate |

The patched files were made from the board's `ALPANA_SOC.srcs/sources_1/imports/verilog_soc_e32/` files (original MD5s: mkeclass `19ace8f4…`, mkriscv `d24e1d5b…`, mkstage0 `b213c319…`). In this repo the patched files are in `hw/rtl/soc/`; the paths `rtl/…` and `sim/…` in the table above are under `hw/cache/`.

## 5. Vivado build (separate project, the old one is untouched)

Everything needed is in `hw/`: the 50 unchanged SoC files, the 3 patched ones, the new `alpana_l1.v`, the top level, boot.mem, IP `.xci` files and constraints.

1. **Create the project:**
   ```
   cd hw/scripts
   vivado -mode batch -source create_project.tcl
   ```
   This makes `hw/vivado/ALPANA_SOC.xpr` from the files in `hw/` only.
2. **Build:** run synthesis, implementation and the bitstream. No IP, XDC, top-level or SDK changes are needed.
3. **Check the reports:**
   * **BRAM:** `report_utilization` should show +6 RAMB36 compared with the old build: 4 for I$ data, 2 for D$ data.
   * **Resources:** the Yosys estimate for the cache alone is ≈ 4.9 k LUT (≈ 250 of them as LUTRAM tags) and 1.25 k FF. The old transactor FIFOs become dead and are trimmed.
   * **Timing:** the earlier build closed at WNS +0.027 ns. Paths to watch:
     * I$ hit: LUTRAM tag → compare → `EN_inst_request_get` / next BRAM address.
     * D$ fast store: tag → write-queue merge compare → `EN_memory_request_get`.
     * D$ load: BRAM → `ld_fmt` → stage-3 DReg.

     If one of these fails, tell me the path. Each one can be cut with a register at the cost of 1 cycle on that operation only.
4. **Test on the board:** flash, then run `alpana_bench` (`perf`, `dhry`, `coremark`, `stress`) over the UART as before. `ALPANA_FAST` still works but is no longer needed: DDR code is cached.

**Fallback:** if a WRAP burst gives trouble through the clock converter or MIG, set `alpana_l1 #(.WRAP(0))` in `mkeclass_e32.v`. It then uses INCR bursts from the line start, which costs a few cycles per miss.

## 6. Next steps to pass the Cortex-M3

These steps are in the core, not in the cache:

1. **Branch prediction in stage 0:** a small BTB plus 2-bit counters. Taken branches would drop from ~5 cycles to ~1, an estimated 20–25 % CPI gain on CoreMark.
2. **Earlier load issue:** send the stage-2 effective address straight to the D$ BRAM, so loads take 2 cycles instead of 3. This needs timing work.
3. **Single-cycle multiply:** use the DSP48 without the 2-stage pipeline wrapper when the result is not needed immediately.
4. **More outstanding writes in the fabric:** make the `FIFO1` → `FIFO2` routing queues deeper.

Steps 1 and 2 together put CoreMark/MHz in the 2–2.5 range. At 80 MHz that is 160–200 CoreMark, which matches or beats the M3's ~172 at its 50 MHz FPGA clock.

## 7. Board bring-up fix: debugger resume (17-11-2026)

On the board, OpenOCD's first `continue` after `load` failed with `unable to resume hart 0` (`dmstatus = 0x3b2`).

**Cause:**
- The E-class takes a debugger **resume as an interrupt on a fetched instruction**: `csrfile.bsv` sets mip bit 13 = `resume_int & core_halted`, and stage 1 injects it on the next decoded instruction.
- `alpana_l1` treated "hart halted" as "invalidate and block all fetches". No instruction reached stage 1, so the resume was never taken.

**Fix** (`alpana_l1.v`; the port is renamed `inv_all_in` and `mkeclass_e32.v` was regenerated):
- While halted, both caches stay invalid and no refill can mark a line valid.
- Fetches and loads are still served, forwarded straight from memory.
- The forwarded word is dropped when the hart enters or leaves halt, so code the debugger wrote while halted is always fetched fresh.

**Verified in Verilator.** A testbench exerciser drives the core's halt/resume request lines with `dm_active = 1`, halting every 100–150 k cycles and staying halted for 3000 cycles:
- Old RTL: 15 halts, **0 resumes**. This reproduces the board failure.
- Fixed RTL: every halt resumed. CoreMark CRC PASS, Dhrystone PASS, and l1test sections [1]–[4] with 0 errors.
- CoreMark with no halts is unchanged at 1.4469/MHz.
