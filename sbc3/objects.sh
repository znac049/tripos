#!/bin/bash
# Make TRIPOS object files for the 68030 from the modules build.sh
# converted: bcpl2sial -> sial-68k TRIPOS -> vasm -Fbin (or GNU as, if
# vasm isn't there), each object then checked by tripobj.py.
#
# Usage: objects.sh SBC3_BCPL_DIR [CINTCODE_DIR]
#   SBC3_BCPL_DIR  mega-micros-sbc3/src/diskimages/src/bcpl, with
#                  sbc3/sial-68k-tripos.patch applied (sial-68k's TRIPOS
#                  switch)
#   CINTCODE_DIR   the host cintsys tree, as for build.sh
# Run build.sh first.  Results: work/tripos/<set>/<module>.{sial,asm,obj},
# logs beside them, summary in work/tripos/summary.txt.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
S=${1:?usage: objects.sh SBC3_BCPL_DIR [CINTCODE_DIR]}
S=$(cd "$S" && pwd)
C=${2:-$HOME/src/Cintpos/ATTIC/BCPL/cintcode}
W=$HERE/work
O=$W/tripos
[ -f "$W/summary.txt" ] || { echo "run build.sh first"; exit 1; }
grep -q 'TRIPOS/S' "$S/cintcode/com/sial-68k.b" ||
  { echo "sial-68k.b has no TRIPOS switch: apply sbc3/sial-68k-tripos.patch"; exit 1; }

if command -v vasmm68k_mot >/dev/null; then ASM=vasm; else ASM=gas; fi
echo "assembling with $ASM"

rm -rf "$O"; mkdir -p "$O/tools" "$O/sys" "$O/c"
export BCPLROOT=$C BCPLPATH=$C/cin BCPLSCRIPTS=$C/s

# The two translators, from the SBC3 tree, as regen.sh makes them
( cd "$S/cintcode" && export BCPLHDRS=$S/cintcode/g &&
  "$C/bin/cintsys" -c "bcpl com/bcpl2sial.b to $O/tools/bcpl2sial" &&
  "$C/bin/cintsys" -c "bcpl com/sial-68k.b to $O/tools/sial-68k" ) > "$O/tools/log" 2>&1
grep -qi error "$O/tools/log" && { cat "$O/tools/log"; exit 1; }

export BCPLHDRS=$W/hdr:$C/g
: > "$O/summary.txt"
for set in sys c; do
  ok=0; bad=0
  for f in "$W/$set"/*.b; do
    m=$(basename "$f" .b)
    grep -qE "^(FAIL|SITE|SKIP) $set/$m\$" "$W/summary.txt" && continue
    o=$O/$set/$m
    ( cd "$W/$set" &&
      "$C/bin/cintsys" -c "$O/tools/bcpl2sial $m.b to $o.sial" &&
      "$C/bin/cintsys" -c "$O/tools/sial-68k $o.sial to $o.asm tripos" ) > "$o.log" 2>&1
    if grep -qE 'in TRIPOS code|More than|Bad ' "$o.asm" 2>/dev/null; then
      grep -E 'in TRIPOS code|More than|Bad ' "$o.asm" >> "$o.log"; r=1
    elif [ $ASM = vasm ]; then
      vasmm68k_mot -Fbin -m68030 -quiet -o "$o.obj" "$o.asm" >> "$o.log" 2>&1 &&
        python3 -I "$HERE/tripobj.py" check "$o.obj" >> "$o.log" 2>&1; r=$?
    else
      python3 -I "$HERE/tripobj.py" gas "$o.asm" "$o.obj" >> "$o.log" 2>&1; r=$?
    fi
    if [ $r = 0 ]; then ok=$((ok+1)); else bad=$((bad+1)); echo "FAIL $set/$m" >> "$O/summary.txt"; fi
  done
  echo "$set: $ok objects, $bad failed" | tee -a "$O/summary.txt"
done
