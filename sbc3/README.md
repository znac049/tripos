# TRIPOS on the SBC3

The port of TRIPOS to the Mega Micros SBC3 (68030): a converter that
brings the TRIPOS BCPL sources to the 2019 Cintcode BCPL dialect, a
68030 object pipeline, the kernel (stages 1 to 3: BLIB, tasks and
devices, then the CompactFlash disc and a file handler), and the host
disc tool. `tripos-port-handoff.md` has the history and the state of
play. Generated files go in `work/`.

From the top of the TRIPOS tree, `make` runs every step below and leaves
the boot image and the disc image in `work/stage3/` (`make help` lists
the targets; `CINTCODE=`, `SBC3_BCPL=` and `DISC_BLOCKS=` set the paths
and the disc size). The scripts can also be run by hand, as follows.

**qemu.** When qemu-m68k and the GNU m68k binutils are installed, each
stage is tested under qemu before its board image is made. The kernel's
LINUX layer maps memory at address 0, as on the board, and Linux only
lets root map below `vm.mmap_min_addr` (65536 on Ubuntu), so the scripts
run qemu-m68k with `-B 0x100000000`, which moves the guest's addresses
up in the host. `QEMU_GUEST_BASE=` changes that, and `QEMU=no` skips
the qemu tests. If TRIPOS can't start under qemu at all, the test is
skipped with a warning and the board images are still made; if it runs
and fails, the build stops.

## TRIPOS -> 2019 Cintcode BCPL: converter and build harness

Front-end check for the TRIPOS port to the SBC3: converts the Cambridge
TRIPOS BCPL sources to the dialect of Martin Richards' 3 Jan 2019 compiler
and compiles every module to Cintcode, so that dialect problems show up
before any 68030 code generation.

## Use

```
./build.sh [TRIPOS_DIR] [CINTCODE_DIR]
#   TRIPOS_DIR   the TRIPOS tree (default: the one this directory is in)
#   CINTCODE_DIR built 2019 cintsys tree (bin/cintsys, cin/, g/)
```

It copies the TRIPOS tree, applies `patches/*.patch`, converts headers and
sources into `work/`, compiles each module, and writes
`work/summary.txt` and per-module logs in `work/log/`.

Current result:

| set | source dir | ok | failed | Cambridge-only | not BCPL |
|---|---|---|---|---|---|
| sys | `lsi4-root/sys/bcpl` | 49 | 0 | 7 | 1 |
| c   | `lsi4-root/com/bcpl` | 108 | 0 | 18 | 1 |

Each header in `g/` and `lsi4-root/g/` also compiles on its own (after
LIBHDR and IOHDR), except `std-libhdr`, which is preprocessor input and not
meant for GET. (`lsi4-root/g/BCPL`, `OLD` and `new` are blank files; `t` and
`test` share their names with commands, whose sources take precedence.)

## 68030 objects

```
./objects.sh SBC3_BCPL_DIR [CINTCODE_DIR]
#   SBC3_BCPL_DIR  mega-micros-sbc3/src/diskimages/src/bcpl, with
#                  sbc3/sial-68k-tripos.patch applied
```

After `build.sh`, this puts every portable module through `bcpl2sial`,
`sial-68k ... tripos` and `vasm -Fbin` (GNU `as` via `tripobj.py` if vasm
isn't on the PATH), and checks each result as a TRIPOS object file. Output
in `work/tripos/`. Current result: all 49 `sys` and 108 `c` modules make
objects with no relocations and a well-formed global table. Nothing has
been run yet: that needs `mlib`, `klib` and the loader.

## Stage 1: the kernel running BLIB

```
./stage1.sh [CINTCODE_DIR]
```

After `build.sh` and `objects.sh`, this builds `work/stage1/tripos1.srec`:
the stage 1 kernel (`kernel/klib68k.asm`), BLIB and a test program
(`kernel/stage1test`), as S-records for Mega-DOS. `load` it, then `go`.
The test prints only failures, then `N passed, M failed`, then asks for
a line of input (which tests `sardch`). The exit status is the number of
failures. If qemu-m68k and the GNU m68k binutils are installed, it first
runs the same test under qemu (68030), with the kernel's console, memory
and exit going to Linux instead of the Mega-DOS BIOS.

## Stage 2: tasks, packets, the console handler and the CLI

```
./stage2.sh [CINTCODE_DIR]
```

Builds `work/stage2/tripos2-test.srec` and `tripos2-cli.srec` with the
stage 2 kernel (`kernel/tripos68k.asm`). `load` one, then `go`: a prologue
hands the board over from Mega-DOS (as its `emutos` command does), moves
the image to $2000 and starts TRIPOS, which then owns the machine (reset
to get back to Mega-DOS).

- `tripos2-test`: task 1 runs `kernel/stage2test` (38 checks of tasks,
  priorities, packets, the clock, hold/release, dqpkt, changepri, flags,
  deletetask and the store, all output through the console handler),
  then reads a line.
- `tripos2-cli`: task 1 is TRIPOS's CLI with `kernel/stage2-cli-init`. It
  prompts `1>`; with no filing system, every command is "Can't load".

Tasks in both: 3 the console handler (sys/bcpl/cohand) on devices -3
and -4 (the DUART, interrupt driven), 4 a stand-in file handler
(`kernel/nofs-handler`) that answers every request "device not mounted".
With qemu-m68k and the GNU m68k binutils, both run under qemu first (the
kernel's LINUX layer maps low memory at 0, so the root node is at $400 as
on the board; the idle task polls the console and the clock).

## Stage 3: the filing system

```
./stage3.sh [CINTCODE_DIR] [DISC_BLOCKS]
```

Builds `work/stage3/tripos3.srec` (the stage 2 kernel with a disc device,
BLIB, the console handler, the SBC3 file handler as task 4, cli-init and
the CLI) and `work/stage3/tripos-disc.img` (plus `.img.gz`), a TRIPOS disc
of DISC_BLOCKS 512-byte blocks (default 65536, 32 MB) with:

- `C`: every command that compiled (`work/tripos/c/*.obj`) and our `EX`
- `S.INITIAL-COMMANDS`: run by cli-init before the console (an `echo`)
- `T`: for temporary files

**The disc.** The kernel's device -5 is the CompactFlash card (16-bit
mode, polled PIO): at boot it reads the MBR and uses the first partition
of type `$7F`. Make one at least DISC_BLOCKS sectors long and write the
image to its start, for instance on Linux (card as `/dev/sdX`, new
partition number N):

```
sudo fdisk /dev/sdX        # n (new partition), t (type) 7f, w
sudo dd if=tripos-disc.img of=/dev/sdXN bs=512 conv=fsync
```

The format is TRIPOS FH3's, as AmigaDOS inherited it (OFS: 512-byte
blocks, root in the middle, "DOS\0" and the root key in block 0), so
`disc/tripdisc.py` and amitools' `xdftool` (as `.hdf`) both read it. The
file handler takes the size from block 0, so the partition may be larger
than the image.

**Booting.** `load` `tripos3.srec`, `go`. cli-init starts the console
handler and the file handler, assigns `CF0:` (the handler), `SYS:` (its
root) and `T:`, runs `SYS:S.INITIAL-COMMANDS`, and sets `SYS:C` as the
command directory. Paths use `.` or `/` between names: `type s.x`,
`ex c`, `copy c.edit to t.e2`. TRIPOS's CLI has no `>` redirection:
commands take `TO` instead (`type x to t.y`).

**The file handler** (`kernel/sbc3-fh`, TRIPOS BCPL) is new: FH3 is not
in the archive. It does locate/freelock/copydir, examine and examinenext
(the FH3 info vector), discinfo, findinput/findoutput (stream buffers
refilled and emptied with ACTION.READ/WRITE, and readwords/writewords),
close, delete, rename and createdir, with a 24-block write-through cache
and the free-block bitmap in store. Writing a file replaces any old one.

**Validation.** While a change is in progress, or a file is open for
output, the handler marks the root's bitmap flag (AmigaDOS's) "not
validated"; when it's done, "validated" again. A disc mounted "not
validated" (left so by a reset part way through a copy, say) is
validated: the tree is walked from the root and every header, extension
and data block checked; an entry that isn't a header of its directory is
cut from its hash chain, a file is truncated at the first block that
isn't its own (and its size made the sum of its data blocks), and the
free-block bitmap is made again from the blocks in use. cli-init says
when it happened ("The TRIPOS disc wasn't left complete: validated, 5
problems fixed"). `validate [disc]` (`kernel/validate`) does it on
request and says what it found; files open for output on the disc must
be closed first. stage3.sh tests it on discs damaged in each of those
ways, and on one left by killing qemu during copies
(`disc/validatetest.py`, checked by tripdisc's checker).

**EX: and EXALL:** are loadable devices: opening `EXALL:dir` (as
`copydir` does) runs the find routine `SYS:H.EXALL` (the archive's
`ex-load`, also `SYS:H.EX`), which starts `SYS:L.EX-HANDLER` in a task of
its own to read out the names in the directory (`type ex:c`). So
`copydir from to [QUIET]` copies a directory tree. It copies with
`readwords`/`writewords`, as TRIPOS did: a file whose length isn't a
whole number of words gets zeros to the end of its last word. (The
handlers' `readwords` returns a negative count at the end of the file,
TRIPOS's convention, which copy and copydir stop on.) copydir joins names
with `.`, so it's for the TRIPOS disc, not FAT0:.

`kernel/ex` is a disc `EX` (the archive's needs the Cambridge fileserver).
It lists a directory by name, without regard to case (`ex dir NOSORT`:
in the handler's order).

**FAT0:** Task 5 (`kernel/sbc3-fat`) is a file handler for the card's
first FAT partition (MBR types `$01 $04 $06 $0B $0C $0E`), on the
kernel's disc device -6; cli-init assigns it `FAT0:`. FAT12, FAT16 and
FAT32, with long names (VFAT) read and written, so TRIPOS, Mega-DOS and
Linux can all share it.

- Names are separated by `/` (FAT names have dots in them):
  `type fat0:bin/readme.txt`, `ex "fat0:Sub Dir"`; quote names with
  spaces. Names match without regard to case.
- A new name that is a valid 8.3 name with each part in one case gets a
  short entry only (lower case with the flags Linux and Windows use);
  anything else gets long-name entries and an alias (`NAME~1.EXT`).
- Everything the TRIPOS disc's handler does: read, write (a file written
  replaces an old one), `ex`, `createdir`, `rename` (also into another
  directory, and changes of case), `delete` (of an empty directory too).
- A sector cache, written through: nothing is held back once a command
  has finished. On FAT32, FSInfo's free count is set to "unknown" when
  TRIPOS first changes the FAT, as Linux expects.
- Under qemu it's the file `fat.disc`. stage3.sh tests FAT12, FAT16 and
  FAT32 images made by `mkfs.vfat` and filled by `mtools`, and checks
  what TRIPOS wrote with `fsck.fat` and `mtools` (dosfstools and mtools
  are needed; without them the test is skipped).

**Booting from a file.** stage3.sh also makes `work/stage3/tripos`: the
same image as `tripos3.srec`, as an ELF program (`kernel/mkelf.py`: one
segment at `$40000`, entered at its first byte), which Mega-DOS runs as
it runs its own programs. Mega-DOS mounts each partition of the card
(`cf0a`, `cf0b`, ...) that it can (ext2 or FAT), and finds a command in
the current directory or in `bin` on any mounted file system. So, with a
FAT partition after the TRIPOS one (the card as `/dev/sdX`):

```
sudo fdisk /dev/sdX            # n, p, 2, (default start), +256M; t, 2, c; w
sudo mkfs.vfat -F 32 /dev/sdX2
sudo mount /dev/sdX2 /mnt
sudo mkdir -p /mnt/bin && sudo cp work/stage3/tripos /mnt/bin/
sudo umount /mnt
```

Then, at Mega-DOS's prompt, `tripos` (or `run /cf0b/bin/tripos`).

On a small card (64 MB, say) the two partitions can share it: 32 MB for
TRIPOS (the default image's size) and the rest FAT16 (too small for
FAT32, which needs 65525 clusters):

```
printf 'label: dos\nstart=2048, size=65536, type=7f\ntype=e\n' | sudo sfdisk /dev/sdX
sudo dd if=work/stage3/tripos-disc.img of=/dev/sdX1 bs=512 conv=fsync
sudo mkfs.vfat -F 16 -n SBC3 /dev/sdX2
```

(and `bin/tripos` on it, as above). For a smaller TRIPOS partition, make
the image to match: `make DISC_BLOCKS=32768` for 16 MB.
Mega-DOS says "cf0a: not mounted" at start-up: that's the TRIPOS
partition, which it can't read. The program could equally go in the
ROM disk's `bin`, with Mega-DOS's other programs.

**DEBUG.** Task 2 runs DEBUG (`kernel/sbc3-debug`): TRIPOS's LSI-4
DEBUG with what depends on the machine changed (32-bit words; functions
are byte addresses, with their names in the 8 bytes before them; our
stack frames and coroutines; the breakpoint instruction; the RAM banks).

- `@S02` talks to DEBUG, `@S01` to the CLI again (the console handler's
  task numbers are two digits).
- Standalone: the kernel calls DEBUG when a task aborts (`abort`, an
  unset global, a store or packet fault), on CTRL/A (it stops the
  console's current task: "BREAK T1"), at a breakpoint, and on an
  exception (a bus or address error, divide by zero, an illegal
  instruction...). It runs with interrupts off, reading and writing the
  DUART itself. `C` goes on (an exception can't: the task is held), `H`
  holds the task, which `C` in interactive DEBUG releases.
- Addresses: `An` (absolute word), `Gn` (global), `Ln` (word n of the
  frame's arguments and locals: L0 is P!3), `Rn` (registers: R0-R7
  d0-d7, R8-R15 a0-a7, R16 the PC, R17 the SR; standalone), `Vn` (DEBUG's
  variables 0-9), `Wn` (the task's TCB), `Yn` (absolute, unchecked);
  numbers in decimal, `#` octal, `#X` hex.
- Commands: `=` print, `N` next word, `I` follow it, `Tn` print n words,
  `U` update, `P` put, `$C $D $O $U $X $F` print as characters, decimal,
  octal, unsigned, hex, or (the default) function names, `X` call a
  function, `Sn` select task n, `C`, `H`.
- Breakpoints: `G250 B1` sets breakpoint 1 on the function in global 250
  (any address expression for a function will do), `B0` lists them,
  `0B1` deletes one; `Cn` at a breakpoint goes on and stops again only
  on the nth time. A breakpoint is trap #14 in the function's first
  halfword; going on, the kernel does that instruction itself (every
  function starts with `move.l a4,(a0)`), so the breakpoint stays. At a
  breakpoint the function's frame isn't made yet: its arguments are R1,
  R2 and R3.
- `E` then: `B` a backtrace (every frame, every coroutine), `T` the top
  frame, `D` down a frame, `V` this frame again, `U` this coroutine,
  `N` the next, `S`/`L` a new stack base or frame; a blank line ends it.
- With no DEBUG task (stage 2), the kernel reports an abort or exception
  and holds the task, as before.

`kernel/debugtest` (in `C`) tries each way in: `debugtest abort`, `bpt`
(set a breakpoint on G250, then `C`), `unset`, `div0`. Under qemu,
breakpoint traps and exceptions arrive as signals (SIGILL, SIGFPE,
SIGSEGV...), handled on a stack of their own; stage3.sh runs a DEBUG
session with paced input (standalone DEBUG has to get its input after
the console handler has taken the command line) and warns if it fails.

**RAM bank 1.** The prologue asks the BIOS for bank 1 (BIOS_RAM_BANK 1)
as well as bank 0. If it's there (4 KB or more), the store chain runs
from the image's end to the top of bank 0, then through one block marked
in use that covers the gap up to bank 1 at `$10000000`, then bank 1 as
a free block. `getvec` steps over the gap like any other block in use,
and never merges across it. The LINUX layer maps a 1 MB bank 1 at the
same address, so qemu tests the same layout. `kernel/memtest` (in `C`)
prints the store chain, then fills every free block it can get with an
address pattern and checks it; `memtest quick` only prints.

**qemu.** The LINUX layer's disc is the file `tripos.disc` in the current
directory. stage3.sh runs a session on a 16384-block disc: `ex`, `ex c`,
`type`, `type ... to`, `copy` (a 49-block file), `rename`, `createdir`,
`delete`, then checks the disc with tripdisc. Copies were also checked
byte for byte against the originals, including a file large enough to
need an extension block, and amitools' fsck finds a disc written by
TRIPOS clean.

## Files

- `tripos2modern.py`: the converter. The docstring lists every rewrite.
  `src` mode for programs, `hdr` mode for headers; `-D TAG` / `-U TAG` for
  conditional compilation (default on: `TRIPOS`, `68000TRIPOS`; the harness
  adds `COMMAND` for commands).
- `build.sh`: harness.
- `stubs/`: headers that are missing from the archive, reconstructed from
  how they are used. Each file says what is known and what is guessed.
  - `PRELOADHDR.h`: preload packet codes and list layout (codes are new;
    they only need to agree among seglib, preload-handler and preload).
  - `ASSIGNLIB.h`: make/delete assignment, modelled on `cli-init`.
  - `GETHEX.h`, `SORTLIST.h`: implemented and tested under cintsys.
  - `OBJINFO.h`: the interface of `com/bcpl/ex`'s copy (manifests, globals
    ug+112..114), its functions decoding the SBC3 handlers' examine reply
    (FH3's info vector): key, size (bytes: 0 and the size), access (all:
    a disc has no protection), type (1 directory, 2 file), date; and
    `objinfo.lock`/`objinfo.obj` to examine a lock or a name. `copydir`,
    `createdir`, `tls` and the EX: handler use it.
  - `FORKSEG.h`: placeholder until klib defines `createtask`'s arguments.
  - `LIBHDR-SBC3.inc`: appended to LIBHDR. Adds `TCB.UPB = 40` and
    `LOWBYTELS = FALSE` (68000 values from `std-libhdr`) and `SPLIT` (old
    name for `splitname`).
- `patches/`: fixes to the TRIPOS sources themselves.
  - `bcpl-syn-default-label.patch`: closes a block before `DEFAULT:`.
  - `ringprint-typo.patch`: `priter.vec` -> `printer.vec`.
  - `cohand-bs-erases.patch`: the console handler takes BS (Backspace,
    `$08`) as DEL (`$7F`), its erase key, as terminals send either.
- `skip.txt`: files that are not BCPL modules.
- `cambridge.txt`: modules needing Cambridge Ring, fileserver, name server,
  IBM 370 or tape libraries. They are still compiled, and reported as SITE
  rather than FAIL; a NOTE appears if one starts compiling.
- `objects.sh`: the 68030 object pipeline (above).
- `kernel/mkelf.py`: wraps a flat image as an ELF program for Mega-DOS.
- `stage1.sh`, `stage2.sh`, `stage3.sh`: the kernel stages (above).
- `kernel/`: `klib68k.asm` (stage 1), `tripos68k.asm` (stages 2 and 3),
  `vasm2gas.py`, `mksrec.py`, and the BCPL: `stage1test`, `stage2test`,
  `nofs-handler`, `stage2-cli-init`, `sbc3-cli-init`, `sbc3-fh`, `ex`,
  `memtest`, `sbc3-debug`, `debugtest`, `sbc3-fat`, `validate`.
- `disc/tripdisc.py`: makes and reads TRIPOS discs on the host
  (`create IMG BLOCKS [NAME]`, `mkdir`, `put`, `get`, `list`, `check`);
  `disc/validatetest.py` tests the validator.
- `tripobj.py`: checks a TRIPOS object file (`check OBJ`), or assembles
  sial-68k's output with GNU `as` and checks that (`gas ASM [OBJ]`).
- `sbc3/sial-68k-tripos.patch`: for the SBC3 repo. Adds the `TRIPOS`
  switch to `cintcode/com/sial-68k.b`, and a note to `native/README.md`.
  Default output is unchanged (checked on 186 Sial files, and the
  committed `blib.asm` regenerates byte for byte). Run `regen.sh` after
  applying it to get the switch into the board's `sial-68k`.
- `stage1.sh`: the stage 1 build (above).
- `kernel/klib68k.asm`: the stage 1 kernel and run-time library. The
  comment at the top explains the image layout and conventions.
- `kernel/stage1test`: the test program, in TRIPOS BCPL.
- `stage2.sh`: the stage 2 build (above).
- `kernel/tripos68k.asm`: the stage 2 kernel. The comment at the top
  explains the memory layout, the task switching and the device interface.
- `kernel/stage2test`, `kernel/sbc3-cli-init`, `kernel/nofs-handler`: the
  stage 2 BCPL (TRIPOS dialect).
- `kernel/vasm2gas.py`: translates the kernel's vasm syntax for GNU `as`
  (used when vasm isn't installed, and for the qemu build).
- `kernel/mksrec.py`: binary to S-records (S3 data, S7 start address).
- `tripos2modern.orig.py`: the version from the previous session, for
  reference.
