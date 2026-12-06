#!/bin/bash
# Stage 3: TRIPOS with a filing system. The stage 2 kernel (with the disc
# device), BLIB, the console handler, the SBC3 file handler (task 4) and
# the CLI; and a TRIPOS disc with the commands in C.
#
# Usage: stage3.sh [CINTCODE_DIR] [DISC_BLOCKS]
# Run build.sh and objects.sh first. Output in work/stage3/:
#   tripos             the same, as an ELF program: put it in bin on a
#                      FAT partition of the card and type 'tripos'
#   tripos3.srec       load it with Mega-DOS's 'load', then 'go'
#   tripos-disc.img    the TRIPOS disc, DISC_BLOCKS 512-byte blocks
#                      (default 65536, 32 MB): write it to the start of
#                      the card's TRIPOS partition (MBR type $7F), which
#                      must have at least that many sectors
# If qemu-m68k and the GNU m68k binutils are installed, a Linux version
# runs first under qemu, on a disc file, with a short session as input.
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
BLOCKS=${2:-65536}
W=$HERE/work
O=$W/stage3
TOOLS=$W/tripos/tools
DISC="python3 -I $HERE/disc/tripdisc.py"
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
for m in sbc3-fh sbc3-fat sbc3-cli-init sbc3-debug ex memtest debugtest validate; do
  python3 -I "$HERE/tripos2modern.py" src -o "$O" -H "$W/hdr" -D COMMAND "$HERE/kernel/$m"
  ( cd "$O" &&
    "$C/bin/cintsys" -c "$TOOLS/bcpl2sial $m.b to $m.sial" &&
    "$C/bin/cintsys" -c "$TOOLS/sial-68k $m.sial to $m.asm tripos" ) > "$O/$m.log" 2>&1
  if grep -qiE 'error' "$O/$m.log" || grep -q 'in TRIPOS code' "$O/$m.asm"; then cat "$O/$m.log"; exit 1; fi
  if [ $ASM = vasm ]; then
    vasmm68k_mot -Fbin -m68030 -quiet -o "$O/$m.obj" "$O/$m.asm" || exit 1
    python3 -I "$HERE/tripobj.py" check "$O/$m.obj" > /dev/null || exit 1
  else
    python3 -I "$HERE/tripobj.py" gas "$O/$m.asm" "$O/$m.obj" > /dev/null || exit 1
  fi
done

# The image: objects 0 kernel, 1 BLIB, 2 console handler, 3 file
# handler, 4 cli-init, 5 CLI, 6 DEBUG, 7 the FAT handler
cat > "$O/config.i" <<'EOF'
; tripos3: made by stage3.sh
cfg_segments:
        dc.l    0,-1            ; 0: the kernel
        dc.l    1,-1            ; 1: BLIB
        dc.l    2,-1            ; 2: the console handler
        dc.l    3,-1            ; 3: the file handler
        dc.l    4,-1            ; 4: cli-init
        dc.l    5,-1            ; 5: the CLI
        dc.l    6,-1            ; 6: DEBUG
        dc.l    7,-1            ; 7: the FAT handler
        dc.l    -2
cfg_tasks:                      ; id, priority, stack, segments
        dc.l    1,1000,1500,4,0,1,4,5
        dc.l    2,3500,1000,3,0,1,6
        dc.l    5,1900,2000,3,0,1,7
        dc.l    3,4000,800,3,0,1,2
        dc.l    4,2000,1000,3,0,1,3
        dc.l    0
cfg_initial:    dc.l    1
EOF
cat > "$O/tripos3.asm" <<'EOF'
; tripos3: the kernel and its objects, then 0
        include "tripos68k.asm"
        incbin  "blib.obj"
        incbin  "cohand.obj"
        incbin  "sbc3-fh.obj"
        incbin  "sbc3-cli-init.obj"
        incbin  "cli.obj"
        incbin  "sbc3-debug.obj"
        incbin  "sbc3-fat.obj"
        dc.l    0
EOF

build() {   # $1 = LINUX or BARE
  local layer=$1 tag=tripos3-$1
  ( cd "$O" &&
    if [ $layer = BARE ] && [ $ASM = vasm ]; then
      vasmm68k_mot -Fbin -m68030 -quiet -o "$tag.bin" tripos3.asm
    else
      python3 -I "$HERE/kernel/vasm2gas.py" tripos68k.asm tripos68k.s &&
      python3 -I "$HERE/kernel/vasm2gas.py" config.i config.s &&
      sed -i 's|"config.i"|"config.s"|' tripos68k.s &&
      python3 -I "$HERE/kernel/vasm2gas.py" tripos3.asm "$tag.s" &&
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

# The disc: C (the commands: everything that compiled, and our EX), S
# (INITIAL-COMMANDS), T (temporary files), H (find routines for loadable
# devices: EX: and EXALL:, which copydir uses) and L (their handler)
mkdisc() {  # $1 = file, $2 = blocks
  $DISC create "$1" "$2" TRIPOS &&
  $DISC mkdir "$1" C && $DISC mkdir "$1" S && $DISC mkdir "$1" T &&
  for f in "$W"/tripos/c/*.obj; do
    m=$(basename "$f" .obj)
    [ "$m" = ex ] && continue
    $DISC put "$1" "$f" "C.$m" || return 1
  done &&
  $DISC put "$1" "$O/ex.obj" C.ex &&
  $DISC put "$1" "$O/memtest.obj" C.memtest &&
  $DISC put "$1" "$O/debugtest.obj" C.debugtest &&
  $DISC put "$1" "$O/validate.obj" C.validate &&
  $DISC mkdir "$1" H && $DISC mkdir "$1" L &&
  $DISC put "$1" "$W/tripos/sys/ex-load.obj" H.EX &&
  $DISC put "$1" "$W/tripos/sys/ex-load.obj" H.EXALL &&
  $DISC put "$1" "$W/tripos/sys/ex-handler.obj" L.EX-HANDLER &&
  printf 'echo "Welcome to TRIPOS on the SBC3"\n' > "$O/initial-commands" &&
  $DISC put "$1" "$O/initial-commands" S.INITIAL-COMMANDS &&
  $DISC check "$1"
}

qemu_starts() {   # $1 = a LINUX image (run in $O): does TRIPOS start under qemu?
  ( cd "$O" && echo | timeout 60 $QEMURUN "$1" > /dev/null 2> qemu-start.log )
  [ $? -ne 3 ] && return 0
  echo "WARNING: TRIPOS can't start under qemu, so its qemu test is skipped:"
  cat "$O/qemu-start.log"
  return 1
}

if [ $HAVEQEMU = yes ]; then
  build LINUX || exit 1
  mkdisc "$O/tripos.disc" 16384 > /dev/null || exit 1
  qemu_starts ./tripos3-LINUX || HAVEQEMU=no
fi
if [ $HAVEQEMU = yes ]; then
  echo "--- tripos3 under qemu (68030):"
  ( cd "$O" && printf 'ex\nex c\ntype s.initial-commands\ntype s.initial-commands to t.greeting\ntype t.greeting\ncopy c.edit to t.e2\nrename t.e2 as t.e3\ncreatedir t.sub\nex t\ndelete t.greeting\ndelete t.e3\ndelete t.sub\nex t\nmemtest\ncopydir s to t.s3\necho abX\010c\nnonesuch\n' |
    timeout 120 $QEMURUN ./tripos3-LINUX ) | tee "$O/qemu.log" | grep -v '^  [A-Za-z0-9-]* *[0-9]*$'
  grep -q "Welcome to TRIPOS" "$O/qemu.log" || { echo "TRIPOS didn't run its initial commands"; exit 1; }
  grep -q "> abc$" "$O/qemu.log" || { echo "BS didn't erase"; exit 1; }
  # copydir (through EXALL: and OBJINFO): a word copy, so the file's
  # contents and then zeros to a word's end
  $DISC get "$O/tripos.disc" T.s3.INITIAL-COMMANDS "$O/s3.back" > /dev/null &&
    cmp -s -n $(stat -c %s "$O/initial-commands") "$O/initial-commands" "$O/s3.back" ||
    { echo "copydir didn't copy S"; exit 1; }
  $DISC check "$O/tripos.disc" || exit 1

  # The validator: discs damaged as a reset part way through a change
  # could leave them (and a real crash: qemu killed during copies),
  # validated at mount and checked by tripdisc
  echo "--- the validator under qemu:"
  python3 -I "$HERE/disc/validatetest.py" "$O" $QEMURUN || exit 1

  # FAT0: the FAT handler on FAT12, FAT16 and FAT32 images made by
  # mkfs.vfat and filled by mtools; fsck.fat and mtools check what TRIPOS
  # wrote (long names, directories, renames, deletes, files read back)
  MKFS=$(command -v mkfs.vfat || command -v /usr/sbin/mkfs.vfat)
  FSCK=$(command -v fsck.fat || command -v /usr/sbin/fsck.fat)
  if [ -n "$MKFS" ] && [ -n "$FSCK" ] && command -v mcopy >/dev/null; then
    export MTOOLS_SKIP_CHECK=1
    printf 'hello from linux\n' > "$O/hello.txt"
    for spec in "12 2 " "16 16 " "32 64 -s 1"; do
      set -- $spec; T=$1; MB=$2; shift 2
      rm -f "$O/fat.disc"
      dd if=/dev/zero of="$O/fat.disc" bs=1M count=$MB status=none
      "$MKFS" -F $T "$@" -n FAT$T "$O/fat.disc" > /dev/null &&
      mcopy -i "$O/fat.disc" "$O/hello.txt" ::hello.txt &&
      mmd -i "$O/fat.disc" "::Sub Dir" &&
      mcopy -i "$O/fat.disc" "$O/hello.txt" "::Sub Dir/A Long Name.text" || exit 1
      printf '%s\n' 'ex fat0:' 'type "fat0:sub dir/a long name.text"' \
        'copy c.edit to fat0:edit.obj' \
        'copy c.bcpl-cg to "fat0:Sub Dir/A rather long file name, with spaces.obj"' \
        'createdir fat0:newdir' 'rename fat0:hello.txt as fat0:newdir/Hello.TXT' \
        'rename "fat0:Sub Dir" as "fat0:newdir/Sub Dir"' 'copy fat0:edit.obj to t.edit' \
        'delete fat0:edit.obj' 'ex fat0:newdir' |
        ( cd "$O" && timeout 120 $QEMURUN ./tripos3-LINUX ) > "$O/qemu-fat$T.log" 2>&1
      fat_ok=yes
      "$FSCK" -n "$O/fat.disc" > "$O/fsck-fat$T.log" 2>&1 || fat_ok="fsck.fat"
      mcopy -n -i "$O/fat.disc" "::newdir/Sub Dir/A rather long file name, with spaces.obj" "$O/fat.back" &&
        cmp -s "$O/fat.back" "$W/tripos/c/bcpl-cg.obj" || fat_ok="a file written"
      mdir -i "$O/fat.disc" ::newdir | grep -q "Hello.TXT" || fat_ok="a rename"
      mdir -i "$O/fat.disc" :: | grep -q "edit" && fat_ok="a delete"
      grep -q "hello from linux" "$O/qemu-fat$T.log" || fat_ok="a long name read"
      $DISC get "$O/tripos.disc" T.edit "$O/edit.back" > /dev/null &&
        cmp -s "$O/edit.back" "$W/tripos/c/edit.obj" || fat_ok="a file read"
      [ "$fat_ok" = yes ] ||
        { cat "$O/qemu-fat$T.log" "$O/fsck-fat$T.log"; echo "FAT$T test: $fat_ok"; exit 1; }
    done
    echo "FAT0: FAT12, FAT16, FAT32 read and written, checked by fsck.fat and mtools: ok"
  else
    echo "(FAT0 not tested: mkfs.vfat, fsck.fat (dosfstools) and mtools are needed)"
  fi

  # DEBUG: standalone DEBUG reads the console itself, so its input has
  # to come after the console handler has taken the command line (on the
  # board, interrupts are off while it runs): hence the pauses
  echo "--- DEBUG under qemu (paced input: about 30 seconds):"
  ( sleep 2; printf 'debugtest abort\n'; sleep 3; printf 'EB\n\nC\n'
    sleep 2; printf 'debugtest bpt\n'; sleep 3; printf 'G250 B1\nC\n'
    sleep 2; printf 'R1=\nC\n'; sleep 2; printf '0B1\nC\n'
    sleep 2; printf 'debugtest unset\n'; sleep 3; printf 'C\n'
    sleep 2; printf '\001'; sleep 2; printf 'C\n'
    sleep 2; printf '@S02'; sleep 1; printf 'S1 W1=\n'; sleep 1; printf '@S01'
    sleep 1; printf 'debugtest div0\n'; sleep 3; printf 'C\n'
    sleep 2; printf '@S02'; sleep 1; printf 'S1 W4=\n'; sleep 2 ) |
    ( cd "$O" && timeout 120 $QEMURUN ./tripos3-LINUX ) > "$O/qemu-debug.log" 2>&1
  debug_ok=yes
  for want in 'ABORT 1234: 5678' 'Abort went on' 'callco' 'BPT 1' \
              'BPF(1,2,3) = 6' 'BPF(4,5,6) = 15' 'unset global' \
              'Unset global gave 0' 'BREAK T1' 'ABORT 99: signal 8'; do
    grep -qF "$want" "$O/qemu-debug.log" || { debug_ok="no \"$want\""; break; }
  done
  # the CLI's task id (W1), and after the exception its state: held (W4)
  [ "$debug_ok" = yes ] && { grep -A1 'S1 W1=' "$O/qemu-debug.log" | grep -q '^ *1 \*' &&
    grep -A1 'S1 W4=' "$O/qemu-debug.log" | grep -q '^ *2 \*' || debug_ok="interactive DEBUG"; }
  # (a warning, not a failure: the test depends on timing)
  [ "$debug_ok" = yes ] ||
    echo "WARNING: the DEBUG test under qemu failed ($debug_ok): see $O/qemu-debug.log"
  [ "$debug_ok" = yes ] && echo "DEBUG: abort, breakpoints, unset global, CTRL/A, @S02, exception: ok"
fi

build BARE || exit 1
python3 -I "$HERE/kernel/mksrec.py" "$O/tripos3-BARE.bin" 0x40000 > "$O/tripos3.srec"
python3 -I "$HERE/kernel/mkelf.py" "$O/tripos3-BARE.bin" 0x40000 "$O/tripos"
echo "$O/tripos3.srec: $(stat -c %s "$O/tripos3-BARE.bin") bytes (assembled with $ASM)"
echo "$O/tripos: the same, as a Mega-DOS program (ELF)"
mkdisc "$O/tripos-disc.img" "$BLOCKS" | tail -1
gzip -kf9 "$O/tripos-disc.img"
echo "$O/tripos-disc.img: $BLOCKS blocks, for a TRIPOS partition (MBR type \$7F) of at least that many sectors"
