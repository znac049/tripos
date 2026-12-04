#!/bin/bash
# Stage 1 image: the kernel (kernel/klib68k.asm), BLIB and a test program
# (kernel/stage1test), as S-records for Mega-DOS's load and go.
#
# Usage: stage1.sh [CINTCODE_DIR]
# Run build.sh and objects.sh first (this uses their BLIB object and the
# translators objects.sh built). Output in work/stage1/:
#   tripos1.srec   load it with Mega-DOS's 'load', then 'go'
#   tripos1.bin    the same, as a binary (it runs wherever it's put)
# If qemu-m68k and the GNU m68k binutils are installed, it also builds a
# Linux version of the image and runs the test under qemu first.
set -u
# The qemu tests: QEMU=no skips them. qemu-m68k runs with -B (guest
# base) QEMU_GUEST_BASE, default 0x100000000, because the LINUX layer
# maps memory at guest address 0, which an ordinary user can't map at
# host address 0 (vm.mmap_min_addr). If TRIPOS can't start under qemu
# at all, the test is skipped with a warning; if it runs and fails, the
# build stops.
QEMURUN="qemu-m68k -cpu m68030 -B ${QEMU_GUEST_BASE:-0x100000000}"
HERE=$(cd "$(dirname "$0")" && pwd)
C=${1:-$HOME/src/Cintpos/ATTIC/BCPL/cintcode}
W=$HERE/work
O=$W/stage1
TOOLS=$W/tripos/tools
[ -x "$TOOLS/sial-68k" ] || [ -f "$TOOLS/sial-68k" ] || { echo "run objects.sh first"; exit 1; }
[ -f "$W/tripos/sys/blib.obj" ] || { echo "no BLIB object: run objects.sh first"; exit 1; }

if command -v vasmm68k_mot >/dev/null; then ASM=vasm; else ASM=gas; fi
GAS="m68k-linux-gnu-as -m68030 --register-prefix-optional"

rm -rf "$O"; mkdir -p "$O"
cp "$HERE/kernel/klib68k.asm" "$W/tripos/sys/blib.obj" "$O/"

# The test program: convert, compile, assemble
export BCPLROOT=$C BCPLPATH=$C/cin BCPLHDRS=$W/hdr:$C/g BCPLSCRIPTS=$C/s
python3 -I "$HERE/tripos2modern.py" src -o "$O" -H "$W/hdr" "$HERE/kernel/stage1test"
( cd "$O" &&
  "$C/bin/cintsys" -c "$TOOLS/bcpl2sial stage1test.b to stage1test.sial" &&
  "$C/bin/cintsys" -c "$TOOLS/sial-68k stage1test.sial to stage1test.asm tripos" ) > "$O/compile.log" 2>&1
if grep -qiE 'error|in TRIPOS code' "$O/compile.log" "$O/stage1test.asm"; then
  cat "$O/compile.log"; exit 1
fi
if [ $ASM = vasm ]; then
  vasmm68k_mot -Fbin -m68030 -quiet -o "$O/stage1test.obj" "$O/stage1test.asm" || exit 1
  python3 -I "$HERE/tripobj.py" check "$O/stage1test.obj" || exit 1
else
  python3 -I "$HERE/tripobj.py" gas "$O/stage1test.asm" "$O/stage1test.obj" || exit 1
fi

cat > "$O/image.asm" <<'EOF'
; The stage 1 image: kernel, BLIB, the test program, then 0
        include "klib68k.asm"
        incbin  "blib.obj"
        incbin  "stage1test.obj"
        dc.l    0
EOF

# A Linux version, run under qemu, if the tools are there
if [ "${QEMU:-yes}" != no ] && command -v qemu-m68k >/dev/null && command -v m68k-linux-gnu-as >/dev/null; then
  ( cd "$O" &&
    python3 -I "$HERE/kernel/vasm2gas.py" klib68k.asm klib68k.s &&
    python3 -I "$HERE/kernel/vasm2gas.py" image.asm image-linux.s &&
    sed -i 's|"klib68k.asm"|"klib68k.s"|' image-linux.s &&
    echo ' .globl entry' >> image-linux.s &&
    $GAS --defsym LINUX=1 -o image-linux.o image-linux.s &&
    m68k-linux-gnu-ld -N -e entry -o image-linux image-linux.o 2>/dev/null ) || exit 1
  echo "--- under qemu (68030):"
  printf 'hello\n' | timeout 60 $QEMURUN "$O/image-linux" | tee "$O/qemu.log"
  echo
  grep -q ' 0 failed' "$O/qemu.log" || { echo "the test failed under qemu"; exit 1; }
fi

# The Mega-DOS image
if [ $ASM = vasm ]; then
  ( cd "$O" && vasmm68k_mot -Fbin -m68030 -quiet -o tripos1.bin image.asm ) || exit 1
else
  ( cd "$O" &&
    python3 -I "$HERE/kernel/vasm2gas.py" image.asm image.s &&
    sed -i 's|"klib68k.asm"|"klib68k.s"|' image.s &&
    python3 -I "$HERE/kernel/vasm2gas.py" klib68k.asm klib68k.s &&
    $GAS -o image.o image.s &&
    m68k-linux-gnu-objcopy -O binary -j .text image.o tripos1.bin ) || exit 1
fi
python3 -I "$HERE/kernel/mksrec.py" "$O/tripos1.bin" 0x40000 > "$O/tripos1.srec"
echo "$O/tripos1.srec: $(stat -c %s "$O/tripos1.bin") bytes, loads at \$40000 (assembled with $ASM)"
