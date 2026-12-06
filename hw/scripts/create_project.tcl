# ============================================================================
# create_project.tcl : rebuild the ALPANA_SOC v1.0 Vivado project from this repo
#   (4-stage Shakti E-class + SP FPU + 16 KB I$ / 8 KB D$, Nexys 4 DDR, 80 MHz)
#   Vivado 2025.2.  Usage (Vivado Tcl console, or batch):
#     cd <repo>/hw/scripts
#     vivado -mode batch -source create_project.tcl          (or: source create_project.tcl)
#   Project: <repo>/hw/vivado/ALPANA_SOC.xpr (git-ignored)
#   Set USE_RTL_MULT 1 to use multiplier_rtl.v instead of the mult_gen IP.
# ============================================================================
puts "### ALPANA_SOC v1.0 create_project.tcl (L1 caches + timing + DRC fixes)"
set USE_RTL_MULT 0
# same board as the original ALPANA_SOC project (the IPs were customized with it;
# the part is the same xc7a100tcsg324-1 as the Nexys 4 DDR, pins come from the XDC)
set BOARD digilentinc.com:arty-a7-100:part0:1.1
set NAME  ALPANA_SOC
set HW    [file normalize [file join [file dirname [info script]] ..]]
set PROJ  [file join $HW vivado]

create_project $NAME $PROJ -part xc7a100tcsg324-1 -force
if {[catch {set_property board_part $BOARD [current_project]} err]} {
  puts "WARNING: could not set board_part $BOARD ($err)"
  puts "         install the Digilent board files, or the MIG IP will not open"
}
puts "### board_part = [get_property board_part [current_project]]"
set_property target_language Verilog [current_project]

# --- RTL: 54 SoC files (incl. alpana_l1.v, the L1 caches) + top level -------
add_files [glob [file join $HW rtl soc *.v]]
add_files [file join $HW rtl top fpga_top.v]
add_files [file join $HW rtl top alpana_xadc_temp.v]
add_files [file join $HW mem boot.mem]

# --- IPs (unchanged configuration) ---------------------------------------------
# Each .xci is copied to the project's own IP location and its OUTPUTDIR is
# pointed at this project's .gen folder, so nothing is generated outside
# hw/vivado.  No upgrade_ip: the IPs are already current for 2025.2.
set ips {clk_wiz_0 mig_7series_0 axi_clock_converter_0}
if {$USE_RTL_MULT} {
  add_files [file join $HW rtl top multiplier_rtl.v]
} else {
  lappend ips multiplier
}
foreach ip $ips {
  set dst [file join $PROJ $NAME.srcs sources_1 ip $ip]
  file delete -force $dst
  file mkdir $dst
  foreach f [glob [file join $HW ip $ip *]] {
    if {[file extension $f] eq ".xci"} {
      set fh [open $f r]; set txt [read $fh]; close $fh
      set txt [string map [list ALPANA_SOC.gen $NAME.gen] $txt]
      set fo [open [file join $dst [file tail $f]] w]; puts -nonewline $fo $txt; close $fo
    } else {
      file copy -force $f $dst
    }
  }
  if {[catch {add_files -norecurse [file join $dst $ip.xci]} err]} {
    puts "### ERROR adding IP $ip : $err"
  } else {
    puts "### added IP $ip"
  }
}
report_ip_status
generate_target all [get_ips]

# --- constraints + top (unchanged) ---------------------------------------------
add_files -fileset constrs_1 [file join $HW constraints constraints.xdc]
add_files -fileset constrs_1 [file join $HW constraints alpana32_l1_timing.xdc]

# --- implementation: the FPU path (ff_input -> rg_result, 21 logic levels) is
#     close to 12.5 ns; use the timing-driven strategy + post-route phys_opt
set_property strategy Performance_ExplorePostRoutePhysOpt [get_runs impl_1]
set_property top fpga_top [current_fileset]
catch {update_compile_order -fileset sources_1}

puts "### ALPANA_SOC project ready: $PROJ/$NAME.xpr"
puts "### Next: launch_runs impl_1 -to_step write_bitstream -jobs 8"
