#!/usr/bin/env bash
# Regression test for names that are not valid Verilog identifiers (backslash in an escaped identifier).
#
# The names stay as they are in the SN design; the Verilog writer spells them as escaped identifiers in
# which a backslash, whitespace, a non-ASCII byte and '~' are written as "~HH". Distinct names must stay
# distinct, including a name that already contains such a spelling. The written file must read back and be
# equivalent to the original design.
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

cat > names.sv <<'SV'
module \sub\m (input logic i, output logic o);
  assign o = ~i;
endmodule

module top (input logic \a\b , input logic \a~5Cb , input logic a_5Cb, input logic c,
            output logic \o\1 , output logic o2);
  logic \w\x ;
  logic y;
  \sub\m \u\0 (.i(c), .o(y));
  assign \w\x = \a\b & \a~5Cb ^ a_5Cb;
  assign \o\1 = ~\w\x & y;
  assign o2 = \a\b | c;
endmodule
SV

"$SN" -V -M top -o names.sn names.sv > names.sn.log 2>&1 || { cat names.sn.log; fail "sn failed on names.sv"; }
"$ABC" -c "@read -M top names.sn; @write names_out.v" > write.log 2>&1 || { cat write.log; fail "writing the design failed"; }

# The three inputs have different spellings.
for name in 'a~5Cb' 'a~7E5Cb' 'a_5Cb'; do
    grep -qF "input \\$name ;" names_out.v || grep -qF "input $name;" names_out.v || { cat names_out.v; fail "missing input $name"; }
done
# No identifier may contain a raw backslash other than the escape introducer.
if grep -E '[^ (,]\\' names_out.v | grep -v '^ *//' > /dev/null; then
    cat names_out.v; fail "unexpected backslash in the written Verilog"
fi

"$SN" -V -M top -o names_out.sn names_out.v > names_out.sn.log 2>&1 || { cat names_out.sn.log; fail "the written Verilog does not read back"; }
cat > cec.abc <<EOF
@read -M top names.sn
@blast -f
&w names.aig
@read -M top names_out.sn
@blast -f
&w names_out.aig
&r names.aig
&cec names_out.aig
EOF
"$ABC" -f cec.abc > cec.log 2>&1 || { cat cec.log; fail "abc failed on the equivalence check"; }
grep -q 'Networks are equivalent' cec.log || { cat cec.log; fail "written design differs from the original"; }
echo "PASS"
