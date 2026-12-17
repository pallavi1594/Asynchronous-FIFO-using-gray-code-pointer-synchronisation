#!/bin/bash
# Parametric-depth regression with Icarus Verilog (iverilog >= 12).
# Usage: cd sim && ./run_depth_regression.sh
cd "$(dirname "$0")"
RTL=../rtl
fail=0; n=0
run() {  # depth wper rper force afm aem rsync
  iverilog -g2012 -o tb.vvp -s async_fifo_depth_tb \
    -P async_fifo_depth_tb.DEPTH=$1 -P async_fifo_depth_tb.WPER_PS=$2 \
    -P async_fifo_depth_tb.RPER_PS=$3 -P async_fifo_depth_tb.FORCE_HANDSHAKE=$4 \
    -P async_fifo_depth_tb.AFM=$5 -P async_fifo_depth_tb.AEM=$6 \
    -P async_fifo_depth_tb.RESET_SYNC=$7 \
    $RTL/*.sv async_fifo_depth_tb.sv || { echo "COMPILE FAIL $*"; fail=1; return; }
  out=$(vvp -n tb.vvp | grep -E "RESULT|ERROR" | head -5)
  echo "$out" | grep RESULT
  echo "$out" | grep -q PASS || { echo "$out"; fail=1; }
  n=$((n+1))
}
DEPTHS="2 3 4 5 7 8 10 16 20 33 64 100"
# 1. All depths x 4 clock ratios x both pointer styles, default margins
for d in $DEPTHS; do
  for clk in "10000 17000" "17000 10000" "10000 13700" "7300 31000"; do
    for force in 0 1; do run $d $clk $force $((d/4)) $((d/4)) 1; done
  done
done
# 2. Extreme almost-full / almost-empty margins, with and without reset sync
for d in $DEPTHS; do
  for m in "1 $((d-1))" "$((d-1)) 1"; do
    for rs in 0 1; do run $d 10000 17000 0 $m $rs; done
  done
done
rm -f tb.vvp
echo "$n configurations run"
[ $fail -eq 0 ] && echo "ALL CONFIGURATIONS PASSED" || echo "SOME CONFIGURATIONS FAILED"
exit $fail
