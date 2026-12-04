#!/bin/bash
# Stage 2 images: the stage 2 kernel (kernel/tripos68k.asm) with BLIB,
# the console handler and either the stage 2 test or the CLI.
#
# Usage: stage2.sh [CINTCODE_DIR]
# Run build.sh and objects.sh first. Output in work/stage2/:
#   tripos2-test.srec  task 1 runs kernel/stage2test
#   tripos2-cli.srec   task 1 is the CLI (with kernel/sbc3-cli-init)
# Load one with Mega-DOS's 'load', then 'go': TRIPOS takes over the
# board (reset it to get back to Mega-DOS).
# If qemu-m68k and the GNU m68k binutils are installed, Linux versions
# are built and run under qemu first, with test input.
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
O=$W/stage2
TOOLS=$W/tripos/tools
[ -f "$TOOLS/sial-68k" ] || { echo "run objects.sh first"; exit 1; }

if command -v vasmm68k_mot >/dev/null; then ASM=vasm; else ASM=gas; fi
GAS="m68k-linux-gnu-as -m68030 --register-prefix-optional"
HAVEQEMU=no
[ "${QEMU:-yes}" != no ] && command -v qemu-m68k >/dev/null && command -v m68k-linux-gnu-as >/dev/null && HAVEQEMU=yes

rm -rf "$O"; mkdir -p "$O"
cp "$HERE/kernel/tripos68k.asm" "$O/"
cp "$W/tripos/sys/blib.obj" "$W/tripos/sys/cohand.obj" "$W/tripos/sys/cli.obj" "$O/"

# Our BCPL: convert, compile, assemble
export BCPLROOT=$C BCPLPATH=$C/cin BCPLHDRS=$W/hdr:$C/g BCPLSCRIPTS=$C/s
for m in nofs-handler stage2test stage2-cli-init; do
  python3 -I "$HERE/tripos2modern.py" src -o "$O" -H "$W/hdr" "$HERE/kernel/$m"
  ( cd "$O" &&
    "$C/bin/cintsys" -c "$TOOLS/bcpl2sial $m.b to $m.sial" &&
    "$C/bin/cintsys" -c "$TOOLS/sial-68k $m.sial to $m.asm tripos" ) > "$O/$m.log" 2>&1
  if grep -qiE 'error|in TRIPOS code' "$O/$m.log" "$O/$m.asm"; then cat "$O/$m.log"; exit 1; fi
  if [ $ASM = vasm ]; then
    vasmm68k_mot -Fbin -m68030 -quiet -o "$O/$m.obj" "$O/$m.asm" || exit 1
    python3 -I "$HERE/tripobj.py" check "$O/$m.obj" > /dev/null || exit 1
  else
    python3 -I "$HERE/tripobj.py" gas "$O/$m.asm" "$O/$m.obj" > /dev/null || exit 1
  fi
done

# An image: $1 = name, $2 = the task 1 program's object(s), $3 = segments
# for task 1 after the kernel and BLIB (object indices)
# Objects: 0 kernel, 1 BLIB, 2 console handler, 3 the stand-in file
# handler, 4... task 1's
image() {
  local name=$1 objs=$2 t1segs=$3 n=4
  {
    echo "; $name: made by stage2.sh"
    echo "cfg_segments:"
    echo "        dc.l    0,-1            ; 0: the kernel"
    echo "        dc.l    1,-1            ; 1: BLIB"
    echo "        dc.l    2,-1            ; 2: the console handler"
    echo "        dc.l    3,-1            ; 3: the stand-in file handler"
    for o in $objs; do echo "        dc.l    $n,-1            ; $n: $o"; n=$((n+1)); done
    echo "        dc.l    -2"
    echo "cfg_tasks:                      ; id, priority, stack, segments"
    set -- $t1segs
    echo "        dc.l    1,1000,1500,$((2+$#)),0,1,$(echo $t1segs | tr ' ' ',')"
    echo "        dc.l    3,4000,800,3,0,1,2"
    echo "        dc.l    4,2000,300,3,0,1,3"
    echo "        dc.l    0"
    echo "cfg_initial:    dc.l    1"
  } > "$O/config-$name.i"
  {
    echo "; $name: the stage 2 kernel and its objects, then 0"
    echo "        include \"tripos68k.asm\""
    echo "        incbin  \"blib.obj\""
    echo "        incbin  \"cohand.obj\""
    echo "        incbin  \"nofs-handler.obj\""
    for o in $objs; do echo "        incbin  \"$o.obj\""; done
    echo "        dc.l    0"
  } > "$O/$name.asm"
}
image tripos2-test "stage2test" "4"
image tripos2-cli "stage2-cli-init cli" "4 5"

build() {   # $1 = image name, $2 = LINUX or BARE
  local name=$1 layer=$2 tag=$1-$2
  ( cd "$O" &&
    cp "config-$name.i" config.i &&
    if [ $layer = BARE ] && [ $ASM = vasm ]; then
      vasmm68k_mot -Fbin -m68030 -quiet -o "$tag.bin" "$name.asm"
    else
      python3 -I "$HERE/kernel/vasm2gas.py" tripos68k.asm tripos68k.s &&
      python3 -I "$HERE/kernel/vasm2gas.py" config.i config.s &&
      sed -i 's|"config.i"|"config.s"|' tripos68k.s &&
      python3 -I "$HERE/kernel/vasm2gas.py" "$name.asm" "$tag.s" &&
      sed -i 's|"tripos68k.asm"|"tripos68k.s"|' "$tag.s" &&
      if [ $layer = LINUX ]; then
        echo ' .globl entry' >> "$tag.s" &&
        $GAS --defsym LINUX=1 -o "$tag.o" "$tag.s" &&
        m68k-linux-gnu-ld -N -e entry -o "$tag" "$tag.o" 2>/dev/null
      else
        $GAS --defsym BARE=1 -o "$tag.o" "$tag.s" &&
        m68k-linux-gnu-objcopy -O binary -j .text "$tag.o" "$tag.bin"
      fi
    fi )
}

qemu_starts() {   # $1 = a LINUX image (run in $O): does TRIPOS start under qemu?
  ( cd "$O" && echo | timeout 60 $QEMURUN "$1" > /dev/null 2> qemu-start.log )
  [ $? -ne 3 ] && return 0
  echo "WARNING: TRIPOS can't start under qemu, so its qemu test is skipped:"
  cat "$O/qemu-start.log"
  return 1
}

if [ $HAVEQEMU = yes ]; then
  build tripos2-test LINUX || exit 1
  build tripos2-cli LINUX || exit 1
  qemu_starts ./tripos2-test-LINUX || HAVEQEMU=no
fi
if [ $HAVEQEMU = yes ]; then
  echo "--- tripos2-test under qemu (68030):"
  printf 'hello there\n' | timeout 60 $QEMURUN "$O/tripos2-test-LINUX" | tee "$O/qemu-test.log"
  grep -q ' 0 failed' "$O/qemu-test.log" || { echo "the stage 2 test failed under qemu"; exit 1; }
  echo "--- tripos2-cli under qemu (68030):"
  printf 'echo hello\nversion\n' | timeout 60 $QEMURUN "$O/tripos2-cli-LINUX" | tee "$O/qemu-cli.log"
  grep -q "Can't load" "$O/qemu-cli.log" || { echo "the CLI didn't run under qemu"; exit 1; }
fi

for name in tripos2-test tripos2-cli; do
  build $name BARE || exit 1
  python3 -I "$HERE/kernel/mksrec.py" "$O/$name-BARE.bin" 0x40000 > "$O/$name.srec"
  echo "$O/$name.srec: $(stat -c %s "$O/$name-BARE.bin") bytes (assembled with $ASM)"
done
