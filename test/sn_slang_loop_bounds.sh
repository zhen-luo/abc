#!/usr/bin/env bash
# Regression test for procedural for-loop bounds in the sn-slang frontend.
#
# 1. The bound depends on a procedural local with a known value, and the loop starts above zero.
# 2. The bound is a constant conjunct next to a data-dependent one (`i < N && !stop`).
# 3. A function returns early under a constant condition; the code after the return (here a division by a
#    still-zero local) is unreachable.
#
# Each result is compared with a hand-written reference by combinational equivalence checking.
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

cat > local_bound.sv <<'SV'
module top (input logic [7:0] a, output logic [7:0] y);
  function automatic logic [7:0] f(input logic [7:0] x);
    int n;
    logic [7:0] r;
    n = 3;
    r = '0;
    for (int i = 1; i < n + 2; i++)
      r[i] = x[i];
    return r;
  endfunction
  always_comb y = f(a);
endmodule
SV
cat > local_bound_ref.sv <<'SV'
module top (input logic [7:0] a, output logic [7:0] y);
  always_comb y = {3'b000, a[4:1], 1'b0};
endmodule
SV

cat > conjunct_bound.sv <<'SV'
module top (input logic [7:0] a, input logic [7:0] b, output logic [3:0] y);
  always_comb begin
    logic stop;
    stop = 1'b0;
    y = '0;
    for (int i = 0; i < 4 && !stop; i++) begin
      y[i] = a[i];
      if (b[i]) stop = 1'b1;
    end
  end
endmodule
SV
cat > conjunct_bound_ref.sv <<'SV'
module top (input logic [7:0] a, input logic [7:0] b, output logic [3:0] y);
  always_comb begin
    y[0] = a[0];
    y[1] = b[0] ? 1'b0 : a[1];
    y[2] = (b[0] | b[1]) ? 1'b0 : a[2];
    y[3] = (b[0] | b[1] | b[2]) ? 1'b0 : a[3];
  end
endmodule
SV

cat > unreachable.sv <<'SV'
module top (input logic [7:0] a, output logic [7:0] y);
  function automatic logic [7:0] f(input int ml, input int dl, input logic [7:0] x);
    int dle;
    logic [7:0] r;
    r = '0;
    if (ml > 8 || ml < dl) return r;
    dle = ml < dl ? ml : dl;
    for (int c = 0; c < (ml / dle); c++)
      r[c] = x[c];
    return r;
  endfunction
  always_comb y = f(4, 8, a);
endmodule
SV
cat > unreachable_ref.sv <<'SV'
module top (input logic [7:0] a, output logic [7:0] y);
  always_comb y = '0;
endmodule
SV

for t in local_bound conjunct_bound unreachable; do
    for v in $t ${t}_ref; do
        "$SN" -V -M top -o "$v.sn" "$v.sv" > "$v.sn.log" 2>&1 || { cat "$v.sn.log"; fail "sn failed on $v.sv"; }
    done
    cat > "$t.cec.abc" <<EOF
@read -M top $t.sn
@blast -f
&w $t.aig
@read -M top ${t}_ref.sn
@blast -f
&w ${t}_ref.aig
&r $t.aig
&cec ${t}_ref.aig
EOF
    "$ABC" -f "$t.cec.abc" > "$t.cec.log" 2>&1 || { cat "$t.cec.log"; fail "abc failed on $t"; }
    grep -q 'Networks are equivalent' "$t.cec.log" || { cat "$t.cec.log"; fail "$t differs from the reference"; }
done
echo "PASS"
