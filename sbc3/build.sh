#!/bin/bash
# Convert TRIPOS BCPL sources and compile them with the 2019 Cintcode BCPL
# front end.  Usage: build.sh [TRIPOS_DIR] [CINTCODE_DIR]
# Results: work/log/<set>/<module>.log, summary in work/summary.txt
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
T=${1:-$(cd "$HERE/.." && pwd)}   # default: the TRIPOS tree this is in
C=${2:-$HOME/src/Cintpos/ATTIC/BCPL/cintcode}
W=$HERE/work
CONV="python3 -I $HERE/tripos2modern.py"

rm -rf "$W"; mkdir -p "$W/orig"
# Work on a copy of the TRIPOS tree with local source fixes applied.
cp -r "$T/g" "$T/lsi4-root" "$T/pdp11" "$T/com" "$W/orig/"
for p in "$HERE"/patches/*.patch; do
  [ -e "$p" ] || continue
  patch -s -d "$W/orig" -p1 < "$p" || { echo "patch failed: $p"; exit 1; }
done
T=$W/orig
mkdir -p "$W/hdr" "$W/sys" "$W/c" "$W/obj/sys" "$W/obj/c" "$W/log/sys" "$W/log/c"

# Headers: lsi4-root/g, then g/ (68000 libhdr wins), extra headers found
# elsewhere in the repo, then local stubs for ones that are missing.
$CONV hdr -H "$W/hdr" $(find "$T/lsi4-root/g" -maxdepth 1 -type f)
$CONV hdr -H "$W/hdr" $(find "$T/g" -maxdepth 1 -type f)
$CONV hdr -H "$W/hdr" "$T/pdp11/sys/fh2manifests" "$T/pdp11/sys/fh3manifests" \
      "$T/com/mail/bcpl/ssplib" "$T/com/mail/bcpl/readtermvec" "$T/com/mappuid"
# Every source file is also a candidate header (GET "XEDITHDR", GET ":COM.BCPL.BCPL").
$CONV hdr -H "$W/hdr" $(find "$T/lsi4-root/com/bcpl" "$T/lsi4-root/sys/bcpl" -maxdepth 1 -type f -size +2c)
$CONV hdr -H "$W/hdr" "$T/lsi4-root/g/libhdr" "$T/g/libhdr"   # re-assert 68000 libhdr
[ -d "$HERE/stubs" ] && cp "$HERE"/stubs/*.h "$W/hdr/" 2>/dev/null
# SBC3 additions to the 68000 libhdr (see stubs/LIBHDR-SBC3.inc)
cat "$HERE/stubs/LIBHDR-SBC3.inc" >> "$W/hdr/LIBHDR.h"

$CONV src -o "$W/sys" -H "$W/hdr" $(find "$T/lsi4-root/sys/bcpl" -maxdepth 1 -type f -size +2c)
$CONV src -o "$W/c"   -H "$W/hdr" -D COMMAND $(find "$T/lsi4-root/com/bcpl" -maxdepth 1 -type f -size +2c)

export BCPLROOT=$C BCPLPATH=$C/cin BCPLHDRS=$W/hdr:$C/g BCPLSCRIPTS=$C/s
: > "$W/summary.txt"
for set in sys c; do
  ok=0; bad=0; skip=0; site=0
  for f in "$W/$set"/*.b; do
    m=$(basename "$f" .b)
    if grep -qE "^$set/$m[[:space:]]" "$HERE/skip.txt"; then
      echo "SKIP $set/$m" >> "$W/summary.txt"; skip=$((skip+1)); continue; fi
    ( cd "$W/$set" && "$C/bin/cintsys" -c "bcpl $m.b to $W/obj/$set/$m" ) \
        > "$W/log/$set/$m.log" 2>&1
    if grep -qiE 'error|unable|bad |missing|not declared' "$W/log/$set/$m.log" \
       || [ ! -s "$W/obj/$set/$m" ]; then
      if grep -qE "^$set/$m[[:space:]]" "$HERE/cambridge.txt"; then
        site=$((site+1)); echo "SITE $set/$m" >> "$W/summary.txt"
      else bad=$((bad+1)); echo "FAIL $set/$m" >> "$W/summary.txt"; fi
    else ok=$((ok+1))
      grep -qE "^$set/$m[[:space:]]" "$HERE/cambridge.txt" && echo "NOTE $set/$m compiles now; drop it from cambridge.txt" >> "$W/summary.txt"
    fi
  done
  echo "$set: $ok ok, $bad failed, $site Cambridge-only, $skip not BCPL" | tee -a "$W/summary.txt"
done
