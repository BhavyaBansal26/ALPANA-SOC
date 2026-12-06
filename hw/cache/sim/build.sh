#!/bin/bash
# build.sh <outdir> <LAT> [extra rtl dir overriding files]
OUT=$1; LAT=$2; OVR=$3
RTL=${RTL:-../../rtl/soc}   # generated SoC Verilog (verilog_soc_e32)
FILES=""
for f in $(ls $RTL/*.v | grep -v -e bram_1rw -e mkSencoder -e mkeclass_axi4lite -e module_decode_word32); do
  b=$(basename $f); if [ -n "$OVR" ] && [ -f $OVR/$b ]; then FILES="$FILES $OVR/$b"; else FILES="$FILES $f"; fi
done
if [ -n "$OVR" ]; then for f in $OVR/*.v; do b=$(basename $f); [ -f $RTL/$b ] || FILES="$FILES $f"; done; fi
verilator --cc --exe --build -j 8 -O3 --x-assign fast --x-initial fast --noassert --no-timing -Wno-fatal -Wno-lint -Wno-style   --top-module tb_top $VFLAGS -GLAT=$LAT $GEXTRA -Mdir $OUT tb_top.v ddr_model.v multiplier_rtl.v $FILES sim_main.cpp -o Vsim > $OUT.build.log 2>&1
tail -3 $OUT.build.log; ls -la $OUT/Vsim
