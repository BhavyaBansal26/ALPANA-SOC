## ============================================================================
## ALPANA32_L1 - extra timing constraints (new file; constraints.xdc is unchanged)
## ============================================================================
## PWM SyncRegister data path (sDataSyncIn -> dD_OUT).  The destination flops sit
## on the LUT-divided PWM clock (a BUFG behind a LUT, ~3 ns skew against
## clk_out1), so the router cannot meet hold on them.  dD_OUT only loads after
## the SyncPulse handshake has crossed (whose dSyncReg1 is already false-pathed
## in constraints.xdc), so this is a CDC by design, not a timing path.
set_false_path -from [get_cells -hier -filter {NAME =~ *pwm_cluster/*pwm_sync_*/sDataSyncIn_reg*}] \
               -to   [get_cells -hier -filter {NAME =~ *pwm_cluster/*pwm_sync_*/dD_OUT_reg*}]

## Low-speed asynchronous I/O: UART, I2C, GPIO, Pmod io*_cell (UART/SPI/PWM via
## pin-mux), external interrupts, the reset button.  All of them are sampled
## through synchronizers or run many core clocks per bit (SPI SCLK is a divided core clock),
## so they carry no board-level I/O timing.  DDR2 pins are constrained by the MIG.
set_false_path -from [get_ports -filter {DIRECTION != OUT && NAME !~ ddr2_* && NAME != sys_clk}]
set_false_path -to   [get_ports -filter {DIRECTION != IN  && NAME !~ ddr2_*}]
