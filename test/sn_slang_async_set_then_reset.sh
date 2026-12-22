#!/usr/bin/env bash
# Regression test for asynchronous controls where the set is tested before the reset in the sn-slang
# frontend (legacy mode, `-c`):
#
#   always_ff @(posedge clk or posedge set or posedge rst)
#     if (set) q <= '1; else if (rst) q <= '0; else q <= d;
#
# A register gives its reset priority over its set, so the frontend must reset only while the reset event is
# active and the set event is not. The mapped register is compared with the same register written with an
# explicit reset condition by combinational equivalence checking.
#
# Run from the repository root; needs ABC_USE_SLANG=1 binaries (abc and sn).

set -eu

ABC=${ABC:-./abc}
case "$ABC" in /*) ;; *) ABC="$PWD/$ABC" ;; esac
SN=${SN:-$(dirname "$ABC")/sn}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"

fail() { echo "FAIL: $1" >&2; exit 1; }

if [ ! -x "$SN" ]; then
    echo "SKIP: sn frontend is not built (use ABC_USE_SLANG=1)"
    exit 0
fi

cat > set_first.sv <<'SV'
module top (input logic clk, input logic set_n, input logic rst, input logic [1:0] d, output logic [1:0] q);
  always_ff @(posedge clk or negedge set_n or posedge rst)
    if (!set_n) q <= '1;
    else if (rst) q <= '0;
    else q <= d;
endmodule
SV
cat > set_first_ref.sv <<'SV'
module top (input logic clk, input logic set_n, input logic rst, input logic [1:0] d, output logic [1:0] q);
  wire rst_only = rst & set_n;
  always_ff @(posedge clk or posedge rst_only or negedge set_n)
    if (rst_only) q <= '0;
    else if (!set_n) q <= '1;
    else q <= d;
endmodule
SV

for v in set_first set_first_ref; do
    "$SN" -c -V -M top -o "$v.sn" "$v.sv" > "$v.sn.log" 2>&1 || { cat "$v.sn.log"; fail "sn failed on $v.sv"; }
done
cat > cec.abc <<EOF
@read -M top set_first.sn
@blast -f
&w set_first.aig
@read -M top set_first_ref.sn
@blast -f
&w set_first_ref.aig
&r set_first.aig
&cec set_first_ref.aig
EOF
"$ABC" -f cec.abc > cec.log 2>&1 || { cat cec.log; fail "abc failed on the equivalence check"; }
grep -q 'Networks are equivalent' cec.log || { cat cec.log; fail "set-first register differs from the reference"; }
echo "PASS"
