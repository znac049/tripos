# TRIPOS on the SBC3: handoff notes

Context for continuing the TRIPOS port in a new session. Updated 4 Dec 2026
(fifth session): a stage 2 kernel (tasks, packets, clock, devices,
interrupts) runs TRIPOS's console handler and CLI under qemu (`1>` prompt;
commands "Can't load" with no filing system). **Both run on the board**
(4 Dec): tripos2-test 38 passed, 0 failed; the CLI prompts and answers. Fourth session: a stage 1 kernel runs BLIB and a 56-check test program
**on the board** (loaded with Mega-DOS's load and go: 56 passed, 0 failed,
console input works), as well as under qemu (68030). Decided on 4 Dec: **bare metal**, not Cintpos.

## The pieces

- **TRIPOS sources:** https://github.com/znac049/tripos (Cambridge, 1976-87). Ports for Nova, PDP-11, LSI-4; the 68000 port's *BCPL* parts are there, but its machine-code kernel is not.
- **The SBC3 repo:** https://github.com/znac049/mega-micros-sbc3. The BCPL system is in `src/diskimages/src/bcpl`: Martin Richards' 3 Jan 2019 Cintcode BCPL running under Mega-DOS, plus a native 68030 path (`native/`, README there): `bcpl2sial` -> `sial-68k` (new, written for this project) -> vasm -> vlink with `libbcpl.a`.
- **Mega-DOS** (formerly MicroMon; `src/mega-dos`): `load` reads S-records from the console, `go [addr]` runs them (start address from the S7/S8/S9 record). A program is called like a C function on a 64 KB stack of its own and should end with BIOS_EXIT. BIOS calls: `trap #0` via a `jsr` to `trap #0; rts`, with &err, three arguments and the call number pushed (putchar 0 (port, ch), getchar 1 (port), exit 3 (code, pid), malloc 13 (size, pid); a program's pid is 2). Only d0 changes. putchar and getchar are raw (no CR/LF translation). Programs load at $40000; Mega-DOS's variables start at $400.
- **Booting another OS from Mega-DOS:** `src/diskimages/src/emutos` and `netbsd` are programs that read the OS image from a file into a heap block, put the CF card back into 16-bit mode, quiet the PI/T (1 ms tick, level 1, vector 68) and DUART interrupts, copy a position-independent trampoline (boot.asm) clear of everything, and jump to it; with interrupts and caches off it copies the image into place and jumps. Bare-metal TRIPOS will boot the same way (it needs $0-$3FF for vectors and the root node at $400).
- **Board:** 68030 at 40 MHz, 8 MB RAM bank 0 at $0, 2 MB bank 1 at $10000000, DUART 68681 at $AD0001, CompactFlash at $AE0000 (16-bit, registers every 2nd byte; /CS1 control block at $AE001C after the IC15 mod), PI/T 68230 at $AF0001, Hex Display at $AB0000, ROM at $C00000. MicroMon is the boot monitor. No /CIIN from the CPLD: keep the data cache off. /AVEC not wired: interrupts need a vector from the device.
- **Port tools:** `tripos-port-tools` bundle: `tripos2modern.py`, `build.sh`, `objects.sh`, `tripobj.py`, `stubs/`, `patches/`, `sbc3/sial-68k-tripos.patch`, `skip.txt`, `cambridge.txt`, README. Not yet committed anywhere.

## What the TRIPOS repo has for the 68000

- `g/libhdr` is the shared LSI-4/68000 header with the **68000 values active**: `bytesperword = 4`, `mcaddrinc = 4` (BCPL pointer = byte address / 4), `rootnode = 256` (byte $400). **Cross-checked** against `lsi4-root/g/std-libhdr` (the authoritative multi-machine LIBHDR) resolved for `68000TRIPOS`: no value differs. std-libhdr also has `tcb.upb = 40` and `lowbytels = FALSE`, which g/libhdr leaves out; the build appends them.
- `com/bcp-com/bcp/mcg`-`mcg7`: a 68000 code generator ("68000 CG (April 1985)") from OCODE. Not needed if we use our own toolchain.
- 68000 assembler (`m68k/m68kasm1-6`, `com/asm68`, `com/asm68020`), disassembler (`m68k/disasm68.b`), debugger spec (`lsi4-root/info/spec/debug68`).
- Portable system in BCPL: `lsi4-root/sys/bcpl` (CLI, loader, seglib, handlers, debug, blib, ...), `com/syslink` (builds the boot image).
- **Command sources are in `lsi4-root/com/bcpl`** (130 files). `lsi4-root/c` holds only 2-byte placeholders for the binaries (464 files of 2 bytes or less across the repo).
- **Missing:** 68000 `klib` (kernel: tasks, scheduler, packets, devices, interrupts; PDP-11 version `pdp11/sys/asm/klib` is 1,892 lines) and `mlib` (BCPL run-time support; PDP-11 `mlib` 475 lines), drivers, bootstrap. `68000-obj` directories hold 2-byte placeholders only.
- **Also missing (found this session):**
  - **The disc file handler (FH3).** No source anywhere in the archive. `pdp11/sys/fhc` is a compile script for `:mike.fh3.bcpl.<name>`, which was not archived. What survives: `pdp11/sys/fh3hdr` (FH3's global map: locate, delete, rename, create, getlock, readblock, getkey, ...), `fh3manifests`, `fh2manifests`, the `ACTION.*` codes in MANHDR, and `pdp11/sys/bcpl/ex`, which decodes FH2 examine data itself (name, key at word 16, type 17, count 18, date from 19).
  - **The `BCPL.` library directory** (headers/libraries GET'd as `"BCPL.xxx"`): preloadhdr, objinfo, assignlib, gethex, sortlist, forkseg, synfind, ringmap, ring, ringssp, bsplib, and others. Reconstructed in `stubs/` where needed (below).

## Front end: all portable modules compile (3 Dec 2026)

Cintsys built as before (from https://github.com/sam-falvo/Cintpos, `ATTIC/BCPL/cintcode`, `make sys CC="gcc -O2 -fcommon -DforLinux -DCALLC -DCINTSYSyes -w" SDLlibs= GLlibs= ASOUND=` after `mkdir -p cin/syscin obj bin` and an empty `SDLcflags.txt`). `build.sh TRIPOS_DIR CINTCODE_DIR` does everything else.

| set | ok | failed | Cambridge-only | not BCPL |
|---|---|---|---|---|
| `lsi4-root/sys/bcpl` (57) | 49 | 0 | 7 | 1 (`b`, a compile script) |
| `lsi4-root/com/bcpl` (127 non-empty) | 108 | 0 | 18 | 1 (`announce`, a pointer to a missing file) |

Previously 36 of 56 in `sys/bcpl`; commands had not been tried. Each header in `g/` and `lsi4-root/g/` also compiles standalone. No compiler warnings anywhere.

### What the converter now does (`tripos2modern.py`)

Old: `||` comments, `[ ]` -> `( )`, upper-case everything. Added:

- GET names normalised: `"86:g.libhdr"`, `"BCPL.ringhdr"`, `"SYS:SYS.BCPL.COHAND"` -> `LIBHDR`, `RINGHDR`, `COHAND`; headers are written as `NAME.h` (the 2019 compiler appends `.h` and matches case exactly).
- `\/` -> `|`, `/\` -> `&`; `*L` -> `*N` in strings (`*E` is still valid: escape, 27).
- Old reserved words the 2019 compiler has commented out of its table: `OR` (TEST ... OR = ELSE), `EQ NE LS GR LE GE LOGOR LOGAND LSHIFT RSHIFT LV RV`.
- `:` in MANIFEST blocks -> `=`.
- `/*` inside comments neutralised (2019 comments nest), including the `/*<TAG ... /*/ ... /*TAG>*/` idiom.
- **Tagged section brackets:** `$)S` closes every section opened since `$(S` (old rule; the 2019 compiler ignores tags). The implied `$)`s are inserted.
- **Conditional compilation resolved in the converter** (`$<T`, `$>T`, primed `$<T'` = if not T, `$~T`, `$$T`, `$$T := expr`). Default tags `TRIPOS`, `68000TRIPOS`; commands also get `COMMAND`. Done here because the 2019 compiler still opens GET files inside skipped regions.
- **Self-GET multi-section files** (debug, cohand, fast-cohand, the TRIPOS BCPL compiler, lked, gasm, ...): the part before the first `.` is the shared header that later sections GET by the file's own name or `""`; it is split out as `NAME.h`. Line numbers are preserved.

### Stubs and patches

- `PRELOADHDR` (preload packet codes 3001-3006 and load-list layout; new values, consistent among seglib, preload-handler and preload).
- `ASSIGNLIB` (make/delete assignment, modelled on `cli-init`).
- `GETHEX`, `SORTLIST`: implemented and tested under cintsys (sort is a stable merge sort).
- `OBJINFO`: interface (manifests, globals ug+112..114) copied from `com/bcpl/ex`; the functions (6 Dec) decode FH3's info vector as our handlers give it (see below).
- `FORKSEG`: **placeholder** until klib's `createtask` is defined.
- `LIBHDR-SBC3.inc`: `TCB.UPB`, `LOWBYTELS`, and `SPLIT : 107` (old name for `splitname`, used by `find`).
- Patches to TRIPOS sources: `bcpl-syn` (close a block before `DEFAULT:`; 2019 BCPL forbids case labels inside a block with declarations), `ringprint` (typo `priter.vec`), `cohand` (6 Dec: BS erases as DEL does: mapped where a typed character comes in, ACT.TTYIN; BS output is unchanged).

### Not ported (`cambridge.txt`)

Cambridge Ring, SSP/BSP, ring name server, Cambridge fileserver, IBM 370 link and tape modules: fserror, ringerror, ringhand-mike, help-fileserver-rc, help-user, padprint-handler, info; ex, alter, protect, balfour-printer, jobmsg, message, send, mapname, ownname, set, setterm, ssp, who, status370, submit370, to370, rdultape, wrultape. `SSPLIB` uses a `%%` (ring 16-bit word) operator with no 2019 equivalent.

**`ex` (directory listing) is in that list** because it is built around fileserver access. We will need a disc-only EX, written with the file handler.

## Back end: TRIPOS objects (4 Dec 2026)

**What TRIPOS needs** (from `blib`'s `loadseg`, PDP-11 `klib`'s `globin`, and the 1985 68000 CG `com/bcp-com/bcp/mcg*`; the spec files in `lsi4-root/info/spec` are stubs saying "removed"):
- Object file: `T.HUNK (1000)`, n, n words; per section; `T.EXT (1005)` optional; `T.END (1002)`. `T.RELOC (1001)` adds the hunk's byte base to a long word at offset/`mcrelocinc`, and `mcrelocinc = 4` on the 68000, so only long-aligned words can be relocated. `mcg` never emitted `T.RELOC`: TRIPOS 68000 code was position independent.
- Section: word 0 = size in words; `12345` + 17-char name if named; each function preceded by its 7-char name (and `23456` if a library routine); at the end the global table `0, (g, byte offset from word 0)..., maxg`, read backwards by `globin`. Function values in globals are byte addresses (as in our native code).
- Global labels exist (a label in code that is also a global, e.g. `ERR.L` in `c`, used with `longjump`); the table holds them like functions.

**sial-68k's TRIPOS switch** (`sbc3/sial-68k-tripos.patch`, against `cintcode/com/sial-68k.b`): emits exactly that layout, position independent (`lea (L,pc)`, PC-relative loads, relative jump tables), data inline behind a branch, no init routine. Whole-word `SELST` inlined: the 2019 compiler turns TRIPOS's `x +:= 1` on a pointer into `SELST`, which the Mega-DOS run time does in C (only `+:=` and `-:=` occur in TRIPOS code). Floating point and field `SELST` are errors in TRIPOS mode (none occur). Without the switch the output is unchanged: identical on all 186 Sial files tried, and the committed `blib.asm` regenerates byte for byte. `vasm -Fbin -m68030` on the output gives the object file directly; no linker, no host converter. **Item 4's format question is settled.**

**Result:** `objects.sh` turns all 157 portable modules into objects: no relocations, well-formed global tables (checked by `tripobj.py`). `blib` is 3,154 words (12.6 KB), `seglib` 311, `cli` 414.

**Caveats:**
- Assembled here with GNU `as` (Debian `binutils-m68k-linux-gnu`) through a syntax translation, because vasm wasn't available in this environment. It needs confirming with vasm (`objects.sh` uses vasm when it's on the PATH and checks its output the same way). In GNU `as`, `ZA0`-`ZA7` are register names, so the translation renames sial-68k's `Z` labels; vasm doesn't care.
- Nothing has been run. That needs `mlib`, `klib` and a loader.
- `DEBUG` (all `debug*` variants) is LSI-4 specific (`instr.entry = #XE27E`, an LSI-4 instruction). A 68000 DEBUG will need its own entry recognition; the 7-char names before entries are already emitted for it.

## Stage 1 kernel (4 Dec 2026)

`kernel/klib68k.asm` in the tools: one task, no scheduler, packets or devices. It provides the machine-code globals that don't need tasks, following the PDP-11 klib and mlib: getvec/freevec (TRIPOS store format: contiguous blocks, size word with low bit = free, zero word at the end, first fit with merging), globin, stop, abort, level, longjump, muldiv (64-bit intermediate), aptovec, createco/deleteco/callco/resumeco/cowait (CO.* layout from LIBHDR; CO_RESP holds the suspended P as a byte address), byteget/byteput, gbytes/pbytes, get2bytes/put2bytes, sardch/sawrch.

- **Image:** `bra.w boot`, then the kernel as a TRIPOS section (its own global table), then TRIPOS object files, then 0. Position independent; runs where loaded. At boot the hunk headers become a segment list in place (each hunk's size word, before word 0, becomes the link) and globin fills the global vector from it. Globals not set point into a table of `bsr.w unsetg`, which reports which global was called and from where.
- **Root stack:** a coroutine stack base with CO.CLLR = -1; START(0) is called on it, and its result (or stop's code) is the exit status.
- **Layer below** (`ifd LINUX`): Mega-DOS BIOS for the board, Linux system calls for qemu. A bare-metal layer (polled DUART, memory from the bank sizes) goes in the same place.
- **Stage 1 can't use the root node** ($400 belongs to Mega-DOS), so its store chain is a kernel variable, and BLIB's root-node users (datstamp, assignments, devicetask) aren't usable yet.
- **BYTEGET (global 15)** is the kernel's: the only BCPL definition is a private, ring-specific one in cli-init.
- **Test:** `kernel/stage1test` (TRIPOS BCPL): writef formats (including writef's GOTOs into a SWITCHON), strings, the store, muldiv, longjump, aptovec, coroutines (generator, stop inside a coroutine, resumeco), bytes, `+:=`/`-:=` (inline SELST), readn through overridden rdch/unrdch, dense and sparse SWITCHON, then a line of console input. Under qemu-m68k -cpu m68030: 56 passed, 0 failed. Planted errors (a wrong expectation, and muldiv reading the wrong argument) were reported correctly.
- **Runs on the board** (4 Dec): `work/stage1/tripos1.srec` (27.5 KB, loads at $40000), all 56 checks pass, and a typed line is echoed and counted correctly. The first board run showed that the LF of the terminal's CR LF, left over from Mega-DOS's command line, read as an empty line; the Mega-DOS layer now drops LF (sardch maps CR to newline).
- `stage1.sh` builds it all; with vasm on the PATH it uses vasm, and it runs the qemu test first when qemu-m68k and the GNU m68k binutils are there.

## Stage 2 kernel (4 Dec 2026)

`kernel/tripos68k.asm`: the PDP-11 klib's model on the 68030.
- **Memory:** vectors at $0 (VBR 0; vectors 0 and 1 hold a jmp to an "unset global" handler, as TRIPOS globals start at 0), root node at $400, idle stack to $C00, kernel stack to $2000, image at $2000, store from the image's end to the top of bank 0. Bank 1 isn't used yet.
- **Boot:** the image starts with a prologue that Mega-DOS's `go` runs. It asks the BIOS for bank 0's size (BIOS_RAM_BANK) and the time (BIOS_TIME), turns off the PI/T timer and DUART interrupts, copies the image to $2000, turns the caches off (CACR $0808) and jumps there. That's the emutos/netbsd hand-over, minus the C program and the file. The kernel then builds the root node, task table, device table and info vector itself, and creates the tasks and segments listed in `config.i` (made by stage2.sh). No syslink.
- **Segments:** each object file's hunks are linked into a list in place, and segments are lists of objects. TCB seglists are TRIPOS's: !1 the kernel, !2 BLIB, !3... the task's own (the CLI re-globins !1 and !2 after each command).
- **Tasks:** TRIPOS TCBs (TCB.UPB 40) with two 68030 words: a saved machine stack pointer and a per-task supervisor stack (400 words). Interrupts and voluntary switches both save all registers below an exception frame on that stack, so resuming is always `sp := TCB_MSP; movem; rte`. A voluntary switch resumes in `yield_resume`, which returns to BCPL with d1, so the scheduler hands a waiting task its packet by changing the saved d1. Scheduler, activation (global vector sized from all sections' maxg, zeroed; root stack; globin; START(pkt)), deactivation, qpkt (task, clock -1, device), taskwait, dqpkt, createtask, deletetask, changepri, hold, release, setflags, testflags, createdev, deletedev, abort: all as the PDP-11. abort (no DEBUG yet) prints the code and holds the task.
- **Devices:** our DCB layout: driver, id, work queue, start, stop, interrupt, then device words. Console input is -3 and output -4, interrupt-driven DUART channel A (vector 64 via IVR). Clock: PI/T at 50 Hz (counter 6250, TCR $A1, vector 65). Interrupt handlers run with all interrupts masked, and switch tasks on exit if a more important task became ready.
- **LINUX layer (qemu):** low memory mapped at 0 (qemu-user allows it), so the same layout; the idle task polls stdin (as the console), writes stdout, and runs the clock from gettimeofday. When input ends and nothing is ready, waiting to print or on the clock queue, the run ends.
- **Tasks configured:** 1 the test or the CLI (pri 1000), 3 the console handler (4000), 4 `nofs-handler` (2000), which answers every packet ERROR.DEVICE.NOT.MOUNTED. BLIB assumes a file handler exists: without task 4, loading a command aborts (181).
- **qemu results:** `tripos2-test`: 38 passed, 0 failed (tasks, priorities, 1,000 packet round trips, delays, two clock packets in order, hold/release, dqpkt from a held task, changepri, flags, deletetask, store chain intact, date from the root node), then console input through the handler. `tripos2-cli`: "TRIPOS starting", `1>`, "Can't load echo", ...
- **Bugs found on the way:** the initial packet must be queued with link 0, not NOTINUSE; the idle task's yield must resume at its loop; the LINUX layer must not end the run while a task is ready.
- **Runs on the board** (4 Dec, first try): `tripos2-test` loaded with `load`, started with `go`: all 38 checks pass and a typed line comes back through the console handler. So the prologue's hand-over, the vectors, the DUART and PI/T interrupts (vectored via IVR/TIVR), the 50 Hz clock (the delay checks are real time), interrupt-time task switching and the interrupt-driven console all work. `tripos2-cli` runs on the board too: "TRIPOS starting", `1>`, "Can't load ex", prompt again.

## Stage 3: the filing system (4 Dec 2026)

- **Disc device -5** in `tripos68k.asm`: packets with DISC_READ 1 / DISC_WRITE 2 (arg1 buffer, arg2 block) and DISC_SIZE 3; done at once (polled) and returned with dev_done. BARE: CompactFlash at $AE0000 in 16-bit mode (feature $81), the MBR's first type-$7F partition, LBA reads $20 and writes $30 of 256 words. LINUX: the file `tripos.disc`. Errors 218 (not mounted) and 219 (I/O).
- **File handler** `kernel/sbc3-fh` (task 4, pri 2000, stack 1000): FH3's format as AmigaDOS OFS (see tripdisc.py's docstring). Mount: the root from block 0's "DOS\0" word 2 (else n/2), the bitmap read into store. Actions listed in the README. Streams: findinput/findoutput fill the SCB (buf, pos, end, arg1 = fcb, func1 replenish, func2 deplete); **func3 is the handler's own** for output, because BLIB's endstream calls func3 without emptying the buffer, and the default (actend) sends close with only the fcb: without it, the last buffer of every file was lost.
- **cli-init** `kernel/sbc3-cli-init` (stage 2's is now `stage2-cli-init`): startup packet to task 4, assignments CF0: SYS: T:, S.INITIAL-COMMANDS, commanddir SYS:C.
- **EX** `kernel/ex`, through examineobject/examinenext. TRIPOS writef widths are one character (`%TU` = 30).
- **LINUX layer fix:** low memory is now mapped PROT_EXEC as well: loaded commands are the first code run from the store, and qemu faulted on them.
- **qemu:** commands load from `SYS:C`; `ex`, `type`, `type .. to`, `copy`, `rename`, `createdir`, `delete` all work; copies byte-exact (49 blocks; 75 blocks with an extension block); a disc written by TRIPOS passes tripdisc's check and amitools' fsck; a 2000-block disc mounts in a 4096-block partition.
- **Runs on the board** (4 Dec, first try): a 16 GB CF card with an MBR (DOS) label (a GPT label won't do: TRIPOS reads MBR type bytes, and fdisk's GPT type 127 is just a menu number for a GUID), partition 1 type $7F, 64 MB, `tripos-disc.img` written to it with dd. `tripos3.srec`: boots, runs S.INITIAL-COMMANDS, `ex c` lists all 109 files; `copy c.edit to t.e2`, `rename`, `createdir`, `type .. to t.greeting`, `type t.greeting`, `delete`. Read back on Linux, `tripdisc.py check` is clean after each stage and the free count is exact (63821 at the start; 63770 with e3 (header + 49 data) and sub; 63819 after the deletes with t.greeting's 2 blocks left); t.greeting's content is right.
- **Writes are never held back:** the block cache is write-through, and the bitmap is written after every request, so everything is on the card once a command returns to the prompt. A reset or card pull while a command is writing can leave the disc inconsistent, and there's no validator yet.
- **Not done:** the handler doesn't support update streams, locks for exclusive access aren't enforced, and `>` redirection isn't in this CLI (it's `TO`).

## Plan agreed so far

Use our own native toolchain rather than the 1985 `mcg`, because its conventions match TRIPOS 68000's data model (32-bit words, BCPL pointer = byte address / 4) and we control the calling convention: A in d1, B in d2, C in d3, P and G as byte addresses in a4 and a5, calls with new frame in a0, function in a1, return address in a2, Cintcode-style frames (P!0 caller's P, P!1 return address, P!2 function).

Work items:
1. ~~Source converter: get all of `sys/bcpl`, the commands and headers compiling.~~ **Done** (front end only).
2. ~~`mlib` for the 68030.~~ **Done in stage 1** (`kernel/klib68k.asm`), except `enter` (68000 only; semantics unknown, nothing portable uses it) and checkstack.
3. ~~`klib` for the 68030.~~ **Done in stage 2** (`kernel/tripos68k.asm`), apart from DEBUG (abort just holds the task). RAM bank 1 done after stage 3. `createtask` is TRIPOS's (seglist, stsize, pri), so `FORKSEG` can now be filled in.
4. ~~Loading: decide the object format.~~ **Settled:** sial-68k's TRIPOS switch + `vasm -Fbin` makes TRIPOS's own format; BCPL `loadseg` reads it unchanged. Left: `globin` in klib (walk the hunk list, read each table backwards, `G!g := hunk byte address + offset`), and `syslink` for the boot image.
5. Drivers and boot: ~~DUART console, PI/T clock~~ done; boot is the image's own prologue from Mega-DOS `go` (no syslink). Left: the CF disk driver, and booting from a file (an `emutos`-style loader program) rather than S-records.
6. ~~File system~~ **Done in stage 3** (own format; FAT later). Was: **writing a disc file handler**, since FH3 is not in the archive. Use `fh3hdr` (routine map), `fh3manifests`, MANHDR `ACTION.*` and the PDP-11 `ex`'s examine layout as the specification; then implement `OBJINFO` and a disc-only `EX`. Also a host tool to build TRIPOS file-system disk images.

Considered and set aside on 4 Dec: **Cintpos** (TRIPOS rebuilt on Cintcode) on top of the Mega-DOS cintsys port, which would have avoided the FH3 gap. The choice is bare metal, so the file handler has to be written (item 6).

## OBJINFO, EX: and copydir (6 Dec 2026)

- `stubs/OBJINFO.h` implemented over FH3's info vector (both handlers give it): key (key!0), size (size!0 0, size!1 bytes: tls splits it into K and bytes, ex prints size!1), access (#X0007: r, w, d), type (filehdr's type.dir 1 / type.file 2 from INFO.DTYPE), date (INFO.DATE, 3 words); objinfo.lock examines a lock (task.filehandler for lock 0), objinfo.obj a name. Its own literals, so it needs no other header. Written in the modern dialect (in hdr mode the converter doesn't change OR to ELSE). Users: copydir, createdir, tls, ex-handler (alter and the archive's ex are Cambridge-only).
- The info vector: com/bcpl/ex gives it 55 words, so the handlers mustn't write beyond; sbc3-fat's root examine zeroed to INFO.UPB (64): now to INFO.COMMENT.
- **Loadable devices:** with no assignment for a device, BLIB's finddevice CALLSEGs `SYS:H.<device>`. The disc now has H.EX and H.EXALL (sys/ex-load: it loads SYS:L.EX-HANDLER and createtasks it with the directory, the SCB and the EXALL flag) and L.EX-HANDLER. copydir opens EXALL:dir.
- **readwords:** TRIPOS's convention (com/bcpl/copy: `writewords(v, ABS res) REPEATUNTIL res<=0`) is a negative result at the end of the file. Both handlers' 'R' now return -n there, the last part-word padded with zeros and counted (it used to drop it). So a word copy of a 37-byte file has 40 bytes.
- **qemu:** `type ex:s`; `copydir s to t.s2`, `copydir c to t.cc` (all 112 identical; the 37-byte file kept, padded to 40); in stage3.sh's session.

## The disc validator (6 Dec 2026)

- **In sbc3-fh.** The root's bitmap flag (bs-50, -1 valid, as AmigaDOS) goes to 0 (`markdirty`) before any request that changes the disc (findoutput, write, 'W', closeoutput, delete, rename, createdir) and back to -1 (`markclean`) after a request once no file is open for output (`openouts`). Mounting with the flag not -1 runs `validate`: `checkdir` walks every hash chain (a link to a block that isn't a header, or one already seen, ends the chain; a good header with the wrong parent or hash slot is skipped over, as a rename reset part way leaves); `checkfile` follows the data keys through the extension blocks, checking each data block (type, owner, sequence, size, checksum) and extension (type, parent, checksum), and truncates at the first bad one (keys cleared, the last good data block's next 0, bytesize the sum of the data blocks'); then the bitmap is made again from the blocks reached, and the counts kept (directories, files, entries cut, files truncated, blocks freed, blocks marked used).
- The startup packet's res2 is the number of problems fixed at mount (-1: none needed); cli-init reports it. 'V' (arg1 a vector for the six counts) validates on request, refused (ERROR.OBJECTINUSE) while a file is open for output, whose data blocks aren't linked yet. `kernel/validate` sends it.
- An interrupted copy leaves an empty file (the header is written with no keys until close): its data blocks are freed.
- **qemu:** `disc/validatetest.py` (in stage3.sh): leaked blocks, lost blocks, a bad extension pointer, a bad data block half way, a hash slot pointing at a non-header, a header in two directories, and qemu killed during copies; each validated at mount, then VALIDATE finds nothing, the flag is -1, and tripdisc's checker (sizes, sequences, bitmap) passes.
- **Not yet on the board.**

## FAT0: (4 Dec 2026)

- **Disc device -6** in the kernel: the disc driver's DCBs have a unit (DCB_UNIT, word 8: 0 TRIPOS, 1 FAT) and, under LINUX, their own file (DCB_FD, word 9). BARE: unit 1 is the first MBR partition of a FAT type ($01 $04 $06 $0B $0C $0E); LINUX: `fat.disc`.
- **The handler** `kernel/sbc3-fat` (task 5, pri 1900, stack 2000; cli-init starts it and assigns FAT0:). The sbc3-fh skeleton (packets, cache, streams, locks); the rest FAT: the BPB at mount (FAT type by cluster count), FAT12/16/32 entries in every FAT copy, clusters allocated from a moving hint, FSInfo set to unknown on the first change. A lock key is the directory entry's position (sector*16 + slot), 0 the root; notfound is -1. Directory scans (`startdir`/`nextent`/`readent`) collect long names and use them if the checksum matches; `entryname` reads a long name backwards from an entry (within its cluster) for examineobject. New entries: an 8.3 name in one case per part gets a short entry (NT case flags for lower case), anything else long-name entries plus a unique alias; directories grow by a cluster when full (a FAT12/16 root can't). Rename makes the new entry before freeing the old (a change of case the other way round), and fixes a moved directory's `..`; it refuses to move a directory into itself.
- Paths: '/' between names, ':' after the device; case-insensitive.
- **Runs on the board** (6 Dec): a 64 MB card, partition 1 TRIPOS (32 MB, type 7f), partition 2 FAT16 (type e, the rest), `bin/tripos` on it.
- **qemu:** FAT12 (2 MB), FAT16 (16 MB) and FAT32 (64 MB, 512-byte clusters) images from mkfs.vfat, filled by mtools: TRIPOS lists and reads long names, writes long and mixed-case names, copies 23 and 36 KB files in and out byte for byte, makes, renames (across directories, and case only) and deletes; fsck.fat -n clean; `..` of a moved directory right; FSInfo unknown. In stage3.sh (skipped without dosfstools and mtools).

## Booting from a file (4 Dec 2026)

- Mega-DOS runs ELF executables (src/mega-dos/elf.c): 32-bit, big-endian, m68k, ET_EXEC, 1-16 program headers, PT_LOAD segments from _PROGRAM_BASE ($40000) up, the entry in one; `run FILE`, or a command name found in the current directory or `/<mount>/bin`. It goes through the same go_run as `go`, so the board image needs no change: `kernel/mkelf.py` wraps tripos3-BARE.bin as one RWX segment at $40000, entry $40000. stage3.sh makes `work/stage3/tripos`.
- The card: Mega-DOS names partitions cf0a, cf0b... in MBR order and tries ext2 and FAT (12/16/32, long names) on each. A FAT partition 2 with `bin/tripos` lets the user type `tripos`. (No start-up script in Mega-DOS, so it can't boot TRIPOS by itself.)
- Checked here: readelf/objdump read it, Mega-DOS's header and segment checks (redone in Python) pass, the image inside is byte-identical to the S-records'. Not yet on the board.

## DEBUG (4 Dec 2026)

- **DEBUG task** `kernel/sbc3-debug` (task 2, pri 3500, stack 1000), from `lsi4-root/sys/bcpl/debug` (the archive's DEBUGs are the LSI-4's and the PDP-11's). Changed: function values are byte addresses and `isfun` checks the 7-character name 8 bytes before the entry; `writearg` prints names from there; frames are ours (P!0 caller P as a byte address, P!1 return, P!2 function, L0 = P!3) and `envtrace` follows them (a coroutine's function frame is above its 6-word header and co_loop's pseudo-frame; a task's START frame is at CO.FRAME); CO.RESUMEPTR is a byte address; a non-running task's P is a4 in the registers on its machine stack (TCB word 12); breakpoints set the word's first halfword to trap #14 and B lists/stores word addresses (`ba<<2` to print); `checkaddr` uses the store's extent from the chain (bank 0, the gap block ending at $10000000, bank 1) and the boot image (root node word 13, RTN_KEND, new: under qemu the image is at $80000000); print styles for 32 bits; abort messages for our codes (99 with the vector or signal, 98 with the caller). Widths: TRIPOS writef's are one character (`%IB` = 11).
- **Kernel:** `abort_k` is now a subroutine: it saves the registers in `deb_pkt` (the PDP-11's DEBPKT: mode, task, code, arg, d0-d7, a0-a7, pc, sr, vector), calls DEBUG's START on its own stack (`deb_sstk`, 2000 words) with the DEBUG task's globals (`deb_call`), then (`deb_after`) holds the task DEBUG names, or returns with the registers (as DEBUG left them) and the interrupts as they were. Holding the current task goes through `deb_holdme`, which yields and returns to the caller when released. Its callers (abort, unset_global, qpkt, getvec, freevec, coroutines) say what happens next. `sardch`/`sawrch` keep the interrupt state (they used to turn interrupts on). BARE: trap #14 (vector 46) and every other exception come to `exc_common`, which fills deb_pkt from the exception frame (sizes by format) and resumes, holds (S_HOLD+S_INT, sched), or panics for an exception in the kernel. LINUX: the same through Linux signals (rt_sigaction with SA_SIGINFO|SA_ONSTACK, on a 2047-word sigaltstack: a task's 400-word machine stack is too small for qemu's frame), with the ucontext's gregs; a held task's PC is pointed at deb_holdme.
- **Breakpoints go on without the trace bit:** at a breakpoint the kernel does the trapped instruction itself if it's `move.l a4,(a0)` ($208C, every compiled function's first), and the breakpoint stays; anything else gets its word put back. (qemu-user can't set the trace bit: move to SR is privileged.)
- **qemu:** abort and continue (with a backtrace through the command's coroutine, "Called from" the CLI's root stack via callco), breakpoints (stop, step, stop again, delete, results right), unset global, CTRL/A ("BREAK T1" from task 3, the console handler's coroutines traced), interactive `@S02` (`S1 W1=`, backtraces of other tasks), divide by zero (signal 8; the task held, state 2). stage3.sh runs this with paced input. Standalone DEBUG reads the console itself, so piped input must come after the console handler has taken the command line; on the board interrupts are off while it runs, so typing is fine.
- `@S02`, not `@S2`: the console handler reads two digits.
- **Runs on the board** (4 Dec): every way in works there too.

## qemu as an ordinary user (4 Dec 2026)

- `make` stopped at the stage 3 qemu test on Bob's machine: the LINUX layer's mmap at guest 0 failed with EPERM. qemu 8.2 maps a 32-bit guest at host address = guest address, and only root may map below vm.mmap_min_addr (65536 on Ubuntu); the sessions here ran as root, so it never showed.
- Fix: the stage scripts run `qemu-m68k -cpu m68030 -B ${QEMU_GUEST_BASE:-0x100000000}`; the LINUX layer prints why if it can't map memory (and exits 3); stage2.sh/stage3.sh skip their qemu test with a warning when TRIPOS can't start (exit 3), so the board images are still made; `QEMU=no` skips the qemu tests. The Makefile exports QEMU and QEMU_GUEST_BASE.
- Checked as a non-root user with mmap_min_addr 65536: stages 2 and 3 pass; QEMU_GUEST_BASE=0 gives the warning and still builds; QEMU=no builds.

## RAM bank 1 (4 Dec 2026)

- The prologue asks BIOS_RAM_BANK for bank 1 too (`bios_bank1`: base, size; size 0 if not fitted, failed its test, or the Mega-DOS is too old to know). The BIOS writes into the image before it's copied down, so boot_common reads it from there.
- Store: with bank 1 (>= 4 KB), bank 0's free block ends 16 bytes below its top; there a block in use (even size) covers the gap to $10000000 (about 64M words); bank 1 is one free block, ending 8 bytes below its top with the 0. RTN.MEMSIZE counts both banks, not the gap. BCPL pointers into bank 1 are $04000000 up: positive, so nothing's upset by signs.
- LINUX layer: a 1 MB bank 1 mmapped at $10000000.
- `kernel/memtest` on the disc: the store map, then 64 KB vectors until getvec fails, an address pattern written and checked. qemu: 1263 K words; 77 vectors, 15 in bank 1, 0 bad.
- Not yet on the board.

Stage 3 is done on the board, with bank 1, DEBUG, booting from a file and FAT0:, and `ex` sorts (6 Dec: by name, case-insensitively; NOSORT for the handler's order). Then the disc validator (6 Dec). Then OBJINFO, EX:/EXALL: and copydir, and BS erasing (6 Dec). The list from the start of stage 3 is done.
