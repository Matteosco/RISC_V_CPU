#!/bin/sh
# Run every unit testbench of tb/unit with GHDL (VHDL-2008).
#   sh tb/unit/run_all.sh          (from the repository root)
# Each testbench checks itself and prints PASS or FAIL.
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
WORK=$(mktemp -d)
cd "$WORK" || exit 1
ghdl -i --std=08 "$ROOT"/rtl/core/*.vhd "$ROOT"/rtl/mem/*.vhd "$ROOT"/rtl/io/*.vhd \
     "$ROOT"/tb/adt7420_model.vhd "$ROOT"/tb/i2c_timing_check.vhd "$ROOT"/tb/unit/tb_*.vhd
pass=0; fail=0
for f in "$ROOT"/tb/unit/tb_*.vhd; do
    tb=$(basename "$f" .vhd)
    if ghdl -m --std=08 "$tb" >/dev/null 2>&1 &&
       ghdl -r --std=08 "$tb" --ieee-asserts=disable-at-0 2>&1 | grep -q "\] PASS"; then
        printf "  %-22s PASS\n" "$tb"; pass=$((pass + 1))
    else
        printf "  %-22s FAIL\n" "$tb"; fail=$((fail + 1))
    fi
done
echo "  $pass passed, $fail failed"
rm -rf "$WORK"
[ "$fail" -eq 0 ]
