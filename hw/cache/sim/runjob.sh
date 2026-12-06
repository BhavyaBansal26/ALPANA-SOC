#!/bin/bash
# runjob.sh <simdir> <prog> <maxcycles> <tag> [plusargs...]   (runs in the background)
#   e.g. ./runjob.sh obj_l1 coremark 30000000 l1 +lat=48
H=$(cd $(dirname $0) && pwd)
D=$H/runs/$4_$2; mkdir -p $D; cp $H/boot.mem $D/; cp $H/$2.hex $D/prog.hex
SIM=$1; MAX=$3; shift 4
cd $D && ( s=$(date +%s); $H/$SIM/Vsim $MAX "$@" > out.log 2> err.log; echo "done $(( $(date +%s)-s )) s" > time.log ) &
