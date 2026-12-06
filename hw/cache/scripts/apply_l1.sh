#!/bin/bash
# apply_l1.sh <dir with the generated SoC Verilog (verilog_soc_e32)> <output dir>
# Writes the 3 patched core files + alpana_l1.v into <output dir>.
set -e
SRC=$1; OUT=$2; HERE=$(cd $(dirname $0) && pwd)
mkdir -p $OUT
python3 $HERE/patch_eclass.py $SRC/mkeclass_e32.v $OUT/mkeclass_e32.v
python3 $HERE/patch_riscv.py  $SRC/mkriscv_e32.v  $OUT/mkriscv_e32.v
python3 $HERE/patch_stage0.py $SRC/mkstage0_e32.v $OUT/mkstage0_e32.v
cp $HERE/../../rtl/soc/alpana_l1.v $OUT/
echo "patched files in $OUT"
