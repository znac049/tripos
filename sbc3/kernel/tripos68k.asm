; TRIPOS kernel for the 68030 (SBC3): stage 2.
;
; The kernel proper: tasks, the scheduler, packets, the clock, devices
; and interrupts, as well as the run-time library of stage 1. It follows
; the PDP-11 klib and mlib (pdp11/sys/asm in the TRIPOS archive); the
; comments note where the 68030 version differs.
;
; Memory (byte addresses):
;   $0000  exception vectors (VBR = 0). Vectors 0 and 1 (reset only) hold
;          a jmp to unset_global: TRIPOS globals start at 0, so calling
;          one that was never set comes here
;   $0400  the root node (RTN.*)
;   $0800  the idle task's stack
;   $0C00  the kernel's own stack (scheduler, task activation), to $2000
;   $2000  this image (bare metal); the store follows it, to the top of
;          RAM bank 0
;
; The image: a prologue that Mega-DOS's go runs (bare metal only), then
; the kernel as a TRIPOS section, then TRIPOS object files, then 0. The
; configuration (config.i, made by the build) says which objects make up
; each segment and which tasks to create. The code is position
; independent. Under the LINUX layer (testing under qemu-m68k) the low
; memory is mapped at 0 and the image stays where Linux loaded it.
;
; Tasks. A TCB is the LIBHDR TCB.* fields, then (68030):
;   TCB_MSP  the task's saved machine stack pointer
;   TCB_MSTK its machine (supervisor) stack, a getvec'd vector
; BCPL never uses the machine stack, but interrupts and kernel code do,
; so each task has one. A task that isn't running has its registers
; saved on its machine stack, below an exception frame (BARE: SR, PC,
; format word; LINUX: PC and a spare long word, as rte isn't allowed in
; user mode, so resume uses rtd #4), and TCB_MSP points at them. Resuming
; any task is: sp := TCB_MSP; movem.l (sp)+,d0-d7/a0-a6; rte (or rtd).
; Interrupts and voluntary switches (taskwait, qpkt to a higher task...)
; save the same way, so all tasks resume alike. A voluntary switch
; resumes at yield_resume, which returns to BCPL with d1, so the
; scheduler can hand a waiting task its packet by changing the saved d1.
;
; BCPL runs with interrupts on (SR $2000). Kernel primitives run with
; interrupts off, from entry until they return or switch tasks.
;
; Devices: -3 console input, -4 console output, -5 the TRIPOS disc, -6
; the FAT partition. A DCB
; (68030 layout, ours) is: DCB_DRIVER (BCPL pointer to the
; driver: word 0 its init routine, word 1 its uninit routine), DCB_ID,
; DCB_WKQ, DCB_START, DCB_STOP, DCB_INT (routine addresses), then device
; words. Routines are called with interrupts off and a3 = the DCB: start
; with a1 = the packet that has just arrived on an empty queue; stop with
; a1 = the head packet being dequeued. They may use d0-d4/a0-a2. An
; interrupt routine finishes the head packet with dev_done.

        machine 68030
        section .text,code

; ---------------------------------------------------------------------
; Constants

ROOTNODE        equ     $400            ; byte address (LIBHDR rootnode=256)
IDLESTACK       equ     $C00            ; top of the idle task's stack
SYSSTACK        equ     $2000           ; top of the kernel's stack
LOADADDR        equ     $2000           ; where the bare image runs
TASKTABUPB      equ     20
DEVTABUPB       equ     20
MSTKWORDS       equ     400             ; a task's machine stack
STACKMARGIN     equ     50
MINSPERDAY      equ     1440
TICKSPERMIN     equ     3000            ; 50 a second
SECS1970TO1978  equ     252460800

; Root node (LIBHDR RTN.*), byte offsets
RTN_TASKTAB     equ     0*4
RTN_DEVTAB      equ     1*4
RTN_TCBLIST     equ     2*4
RTN_CRNTASK     equ     3*4
RTN_BLKLIST     equ     4*4
RTN_DEBTASK     equ     5*4
RTN_DAYS        equ     6*4
RTN_MINS        equ     7*4
RTN_TICKS       equ     8*4
RTN_CLWKQ       equ     9*4
RTN_MEMSIZE     equ     10*4
RTN_INFO        equ     11*4
RTN_KSTART      equ     12*4
RTN_KEND        equ     13*4            ; (ours) the end of the boot image
RTN_UPB         equ     24

; TCB (LIBHDR TCB.*, then ours), byte offsets
TCB_LINK        equ     0*4
TCB_TASKID      equ     1*4
TCB_PRI         equ     2*4
TCB_WKQ         equ     3*4
TCB_STATE       equ     4*4
TCB_FLAGS       equ     5*4
TCB_STSIZ       equ     6*4
TCB_SEGLIST     equ     7*4
TCB_GBASE       equ     8*4
TCB_SBASE       equ     9*4
TCB_MSP         equ     12*4
TCB_MSTK        equ     13*4
TCB_UPB         equ     40              ; LIBHDR TCB.UPB for the 68000

; Task states (LIBHDR STATE.*)
S_PKT           equ     1
S_HOLD          equ     2
S_WAIT          equ     4
S_INT           equ     8
S_DEAD          equ     12

; Packets (LIBHDR PKT.*)
PKT_LINK        equ     0*4
PKT_ID          equ     1*4
PKT_TYPE        equ     2*4
PKT_RES1        equ     3*4
PKT_RES2        equ     4*4
PKT_ARG1        equ     5*4
PKT_ARG2        equ     6*4
NOTINUSE        equ     -1

; DCB
DCB_DRIVER      equ     0*4
DCB_ID          equ     1*4
DCB_WKQ         equ     2*4
DCB_START       equ     3*4
DCB_STOP        equ     4*4
DCB_INT         equ     5*4
DCB_UPB         equ     8

; Info vector (LIBHDR INFO.*)
INFO_MCTYPE     equ     0*4
INFO_ASSIGN     equ     1*4
INFO_DEVICES    equ     2*4
INFO_HANDLERS   equ     3*4
INFO_SYSTYPE    equ     4*4
INFO_UPB        equ     8

; Globals (LIBHDR)
G_START         equ     1
G_STOP          equ     2
G_GBYTES        equ     8
G_PBYTES        equ     9
G_RESULT2       equ     10
G_RETURNCODE    equ     11
G_STACKBASE     equ     12
G_TCB           equ     13
G_TASKID        equ     14
G_BYTEGET       equ     15
G_BYTEPUT       equ     16
G_LEVEL         equ     17
G_LONGJUMP      equ     18
G_MULDIV        equ     19
G_APTOVEC       equ     20
G_SARDCH        equ     21
G_SAWRCH        equ     22
G_CREATECO      equ     23
G_DELETECO      equ     24
G_CALLCO        equ     25
G_COWAIT        equ     26
G_RESUMECO      equ     27
G_GLOBIN        equ     28
G_GETVEC        equ     29
G_FREEVEC       equ     30
G_CREATEDEV     equ     31
G_DELETEDEV     equ     32
G_CREATETASK    equ     33
G_DELETETASK    equ     34
G_CHANGEPRI     equ     35
G_SETFLAGS      equ     36
G_TESTFLAGS     equ     37
G_ABORT         equ     38
G_HOLD          equ     39
G_RELEASE       equ     40
G_TASKWAIT      equ     41
G_QPKT          equ     42
G_DQPKT         equ     43
G_GET2BYTES     equ     94
G_PUT2BYTES     equ     95

; Coroutine stack base (LIBHDR CO.*), byte offsets
CO_LINK         equ     0*4
CO_CLLR         equ     1*4
CO_SEND         equ     2*4
CO_RESP         equ     3*4
CO_FUNC         equ     4*4
COFRAME         equ     6

; TRIPOS object file items, and fault codes (PDP-11 klib)
T_HUNK          equ     1000
T_END           equ     1002
SECWORD         equ     12345
E_BADID         equ     101
E_BADPRI        equ     102
E_NOSTORE       equ     103
E_DEVTABFULL    equ     104
E_TASKTABFULL   equ     105
E_NOTDELDEV     equ     107
E_NOTDELTASK    equ     108
E_DQPKT         equ     109
E_HELD          equ     110
E_GLOBIN        equ     111
E_UNSETGLOBAL   equ     98
E_COROUTINE     equ     195
E_ACTIVATE      equ     196
E_STORE         equ     197
E_PKTINUSE      equ     198
E_FREEVEC       equ     199
E_EXCEPTION     equ     99              ; DEBUG: "trap @": arg = the PC

; DEBUG's packet (deb_pkt) for standalone entry, as the PDP-11's DEBPKT:
; mode (0 restart, 1 abort, 2 breakpoint), task (0: the kernel), code,
; arg, then the registers d0-d7, a0-a7, pc, sr (as Linux's gregs), and
; the exception vector (a signal under LINUX: negative)
DEB_MODE        equ     0
DEB_TASK        equ     4
DEB_CODE        equ     8
DEB_ARG         equ     12
DEB_D0          equ     16
DEB_A0          equ     48
DEB_A4          equ     64
DEB_A6          equ     72
DEB_A7          equ     76
DEB_PC          equ     80
DEB_SR          equ     84
DEB_VEC         equ     88
DEB_LONGS       equ     23
DEBSTACK        equ     2000            ; words: standalone DEBUG's stack
INSTR_BPT       equ     $4e4e           ; trap #14: a breakpoint
INSTR_ENTRY     equ     $208c           ; move.l a4,(a0): every function's first

ARG2            equ     16
ARG3            equ     20

; Hardware (bare metal)
DUART           equ     $AD0001
DU_SRA          equ     2
DU_RBA          equ     6
DU_TBA          equ     6
DU_ISR          equ     10
DU_IMR          equ     10
DU_IVR          equ     24
DU_TXRDYA       equ     1               ; ISR/IMR bits
DU_RXRDYA       equ     2
PIT             equ     $AF0001
PIT_TCR         equ     32
PIT_TIVR        equ     34
PIT_CPRH        equ     38
PIT_CPRM        equ     40
PIT_CPRL        equ     42
PIT_TSR         equ     52
PIT_COUNT       equ     6250            ; 10 MHz / 32 / 6250 = 50 Hz
VEC_DUART       equ     64
VEC_PIT         equ     65
VEC_BPT         equ     46              ; trap #14

; The CompactFlash card (16-bit mode; registers every second byte)
CF              equ     $AE0000
CF_DATA         equ     0
CF_FEATURE      equ     2
CF_ERROR        equ     2
CF_COUNT        equ     4
CF_LBA0         equ     6
CF_LBA1         equ     8
CF_LBA2         equ     10
CF_LBA3         equ     12              ; and drive/head
CF_STATUS       equ     14
CF_COMMAND      equ     14
CF_BSY          equ     7               ; status bits
CF_DRQ          equ     3
CF_ERR          equ     0
CF_DWF          equ     5
CF_READ         equ     $20
CF_WRITE        equ     $30
CF_SETFEATURES  equ     $EF
CF_TIMEOUT      equ     2000000
PART_TRIPOS     equ     $7F             ; the TRIPOS partition's MBR type

; The disc device (-5): packet types, and its DCB's own words
DISC_READ       equ     1               ; arg1 = buffer (128 words), arg2 = block
DISC_WRITE      equ     2
DISC_SIZE       equ     3               ; res1 := the number of blocks
DCB_BASE        equ     6*4             ; the partition's first sector
DCB_SIZE        equ     7*4             ; and its size (0: no disc)
DCB_UNIT        equ     8*4             ; 0 the TRIPOS partition, 1 FAT
DCB_FD          equ     9*4             ; (LINUX) the file
E_NOTMOUNTED    equ     218
E_DISCIO        equ     219             ; (a transfer failed)

; Mega-DOS BIOS calls (for the prologue)
BIOS_RAM_BANK   equ     22
BIOS_TIME       equ     24

; Linux system calls (the LINUX layer)
SYS_EXIT        equ     1
SYS_READ        equ     3
SYS_WRITE       equ     4
SYS_OPEN        equ     5
SYS_LSEEK       equ     19
SYS_GETTIMEOFDAY equ    78
SYS_POLL        equ     168
SYS_MMAP2       equ     192
SYS_RT_SIGACTION equ    174
SYS_SIGALTSTACK equ     186
LOWMEM          equ     4194304         ; mapped at 0 for the LINUX layer
LINUXSTORE      equ     $10000
BANK1BASE       equ     $10000000       ; bank 1 on the board (A28)
LXBANK1         equ     $100000         ; the LINUX layer's bank 1: 1 MB

; ---------------------------------------------------------------------
; The image starts here

entry:
        bra.w   prologue

        cnop    0,4
khunk:  dc.l    T_HUNK,(KHE-KHS)/4
KHS:    dc.l    (KHE-KHS)/4
        dc.l    SECWORD
        dc.b    17,"KLIB68K stage 2  ",0,0

; ---------------------------------------------------------------------
; Prologue (bare metal): run by Mega-DOS's go, as a program. Asks the
; BIOS for the RAM and the time, quietens the devices Mega-DOS set going
; (as its emutos command does), copies the image to LOADADDR and starts
; it there with interrupts and caches off. There's no going back.

        cnop    0,4
        dc.b    7,"prologu"
prologue:
        ifd     LINUX
        bra     boot_linux
        else
        lea     (bios_bank0,pc),a0      ; bank 0: base, size
        pea     (bioserr,pc)
        pea     4(a0)
        pea     (a0)
        clr.l   -(sp)
        move.l  #BIOS_RAM_BANK,-(sp)
        bsr     pro_trap
        lea     20(sp),sp
        lea     (bios_bank1,pc),a0      ; bank 1: base, size (0 if it isn't
        pea     (bioserr,pc)            ; fitted or failed its test; an old
        pea     4(a0)                   ; Mega-DOS that doesn't know bank 1
        pea     (a0)                    ; leaves it 0)
        move.l  #1,-(sp)
        move.l  #BIOS_RAM_BANK,-(sp)
        bsr     pro_trap
        lea     20(sp),sp
        pea     (bioserr,pc)            ; the time (seconds since 1970)
        clr.l   -(sp)
        clr.l   -(sp)
        clr.l   -(sp)
        move.l  #BIOS_TIME,-(sp)
        bsr     pro_trap
        lea     20(sp),sp
        move.l  d0,d3

        move.w  #$2700,sr               ; ours from here on
        lea     PIT,a0
        clr.b   PIT_TCR(a0)             ; timer off
        move.b  #1,PIT_TSR(a0)
        lea     DUART,a0
        clr.b   DU_IMR(a0)              ; no DUART interrupts

        ; Copy the image down: from entry to the 0 after the last object
        lea     (entry,pc),a0
        lea     (khunk,pc),a1
.find:  move.l  (a1),d0
        cmp.l   #T_HUNK,d0
        bne.s   .nothunk
        move.l  4(a1),d0
        lea     8(a1,d0.l*4),a1
        bra.s   .find
.nothunk:
        tst.l   d0
        beq.s   .end
        addq.l  #4,a1                   ; T_END
        bra.s   .find
.end:   addq.l  #4,a1                   ; past the 0
        move.l  a1,d1
        sub.l   a0,d1                   ; bytes
        lsr.l   #2,d1
        move.l  #LOADADDR,a1
        move.l  (bios_bank0+4,pc),d0    ; bank 0's size (its top, from 0)
        move.l  d3,d2                   ; the time
        subq.l  #1,d1
.copy:  move.l  (a0)+,(a1)+
        dbra    d1,.copy
        sub.l   #$10000,d1              ; (dbra counts 16 bits)
        bpl.s   .copy
        move.l  #$0808,d1               ; clear and disable the caches
        movec   d1,cacr
        move.l  #SYSSTACK,sp
        move.l  #LOADADDR+(boot_bare-entry),a0
        jmp     (a0)                    ; d0 = RAM top, d2 = time

pro_trap:
        trap    #0
        rts
        endif

; ---------------------------------------------------------------------
; Boot. The layer below sets up memory and the devices, then joins
; boot_common with d0 = the store's start, d1 = its end, d2 = the time
; (seconds since 1970).

        ifd     LINUX
boot_linux:
        move.l  #SYS_MMAP2,d0           ; low memory, mapped at 0
        moveq   #0,d1
        move.l  #LOWMEM,d2
        moveq   #7,d3                 ; READ | WRITE | EXEC: loaded code runs here
        moveq   #$32,d4                 ; PRIVATE | ANONYMOUS | FIXED
        moveq   #-1,d5
        moveq   #0,d6
        trap    #0
        tst.l   d0
        bne     lx_nomem
        move.l  #SYS_MMAP2,d0           ; and a bank 1 where the board's is
        move.l  #BANK1BASE,d1
        move.l  #LXBANK1,d2
        moveq   #7,d3
        moveq   #$32,d4
        moveq   #-1,d5
        moveq   #0,d6
        trap    #0
        cmp.l   #BANK1BASE,d0
        bne.s   .nobank1
        lea     (bios_bank1,pc),a0
        move.l  d0,(a0)+
        move.l  #LXBANK1,(a0)
.nobank1:
        bsr     lx_now
        move.l  d0,d2
        move.l  #SYSSTACK,sp
        move.l  #LINUXSTORE,d0
        move.l  #LOWMEM,d1
        bra     boot_common
lx_nomem:                               ; (d0 = -errno)
        moveq   #SYS_WRITE,d0
        moveq   #2,d1
        lea     (msg_lxmap,pc),a0
        move.l  a0,d2
        moveq   #msg_lxmap_end-msg_lxmap,d3
        trap    #0
        moveq   #SYS_EXIT,d0
        moveq   #3,d1
        trap    #0
msg_lxmap:
        dc.b    "TRIPOS (qemu): can't map memory at address 0. Run qemu-m68k with"
        dc.b    " -B 0x100000000 (or as root): see sbc3/README.md",10
msg_lxmap_end:
        cnop    0,4
        else
boot_bare:
        move.l  d0,d1                   ; the store: after the image ...
        move.l  d2,-(sp)
        lea     (khunk,pc),a1
.find:  move.l  (a1),d0
        cmp.l   #T_HUNK,d0
        bne.s   .nothunk
        move.l  4(a1),d0
        lea     8(a1,d0.l*4),a1
        bra.s   .find
.nothunk:
        tst.l   d0
        beq.s   .end
        addq.l  #4,a1
        bra.s   .find
.end:   lea     4+15(a1),a1
        move.l  a1,d0
        and.b   #$f0,d0
        move.l  (sp)+,d2                ; ... to the top of bank 0
        bsr     bare_vectors
        endif

boot_common:
        ; The root node
        lea     ROOTNODE,a0
        moveq   #RTN_UPB,d3
.clrrn: clr.l   (a0)+
        dbra    d3,.clrrn
        lea     ROOTNODE,a6             ; a6 = the root node, from here on

        ; The time (seconds since 1970) as TRIPOS days, minutes, ticks
        sub.l   #SECS1970TO1978,d2
        bcc.s   .timeok
        moveq   #0,d2
.timeok:
        move.l  d2,d3
        divul.l #86400,d4:d3            ; d3 = days, d4 = seconds today
        move.l  d3,RTN_DAYS(a6)
        move.l  d4,d3
        divul.l #60,d5:d3               ; d3 = minutes, d5 = seconds
        move.l  d3,RTN_MINS(a6)
        mulu.l  #50,d5
        move.l  d5,RTN_TICKS(a6)

        ; The store: one free block, ending with a 0. With bank 1, bank
        ; 0's block is followed by one in use that covers the gap up to
        ; bank 1 (so getvec steps over the gap, and never merges across
        ; it), then a free block for bank 1 and the 0. Block sizes are
        ; even (the low bit marks a free block); d0, d1 and bank 1's
        ; base and size are multiples of 16.
        move.l  (bios_bank1+4,pc),d4    ; bank 1's size
        cmp.l   #4096,d4
        bhs.s   .twobanks
        move.l  d1,d3
        sub.l   d0,d3                   ; bytes
        lsr.l   #2,d3
        subq.l  #2,d3
        and.b   #$fe,d3                 ; even
        move.l  d0,a0
        move.l  d3,d4
        addq.l  #1,d4
        move.l  d4,(a0)
        clr.l   (a0,d3.l*4)
        bra.s   .stored
.twobanks:
        move.l  d0,a0                   ; bank 0: d0 to d1-16, free
        move.l  d1,d3
        sub.l   #16,d3
        sub.l   d0,d3
        lsr.l   #2,d3                   ; words (a multiple of 4)
        move.l  d3,d5
        addq.l  #1,d5
        move.l  d5,(a0)
        lea     (a0,d3.l*4),a0          ; the gap: d1-16 to bank 1, in use
        move.l  (bios_bank1,pc),d5
        move.l  d5,d6
        sub.l   a0,d6
        lsr.l   #2,d6
        move.l  d6,(a0)
        move.l  d5,a0                   ; bank 1: free, to its end-8, then 0
        sub.l   #8,d4
        lsr.l   #2,d4                   ; words (4n-2: even)
        move.l  d4,d5
        addq.l  #1,d5
        move.l  d5,(a0)
        clr.l   (a0,d4.l*4)
        add.l   d4,d3                   ; total words
.stored:
        lsr.l   #2,d0
        move.l  d0,RTN_BLKLIST(a6)
        lsr.l   #8,d3                   ; size in 1K words
        lsr.l   #2,d3
        move.l  d3,RTN_MEMSIZE(a6)

        lea     (entry,pc),a0
        move.l  a0,RTN_KSTART(a6)
        lea     (khunk,pc),a1           ; the image's end: after the 0
.kend:  move.l  (a1),d0                 ; that ends its objects
        cmp.l   #T_HUNK,d0
        bne.s   .knothunk
        move.l  4(a1),d0
        lea     8(a1,d0.l*4),a1
        bra.s   .kend
.knothunk:
        tst.l   d0
        beq.s   .kdone
        addq.l  #4,a1                   ; T_END
        bra.s   .kend
.kdone: addq.l  #4,a1
        move.l  a1,RTN_KEND(a6)

        ; Standalone DEBUG's stack
        move.l  #DEBSTACK,d1
        bsr     getvec_z
        lea     (deb_sstk,pc),a0
        move.l  d1,(a0)
        ifd     LINUX
        bsr     lx_signals
        endif

        ; Calling address 0 (an unset global) goes to unset_global
        move.w  #$4ef9,0                ; jmp abs.l
        lea     (unset_global,pc),a0
        move.l  a0,2

        ; The task and device tables, and the info vector
        move.l  #TASKTABUPB,d1
        bsr     getvec_z
        move.l  d1,RTN_TASKTAB(a6)
        lsl.l   #2,d1
        move.l  d1,a0
        move.l  #TASKTABUPB,(a0)
        move.l  #DEVTABUPB,d1
        bsr     getvec_z
        move.l  d1,RTN_DEVTAB(a6)
        lsl.l   #2,d1
        move.l  d1,a0
        move.l  #DEVTABUPB,(a0)
        move.l  #INFO_UPB,d1
        bsr     getvec_z
        move.l  d1,RTN_INFO(a6)
        lsl.l   #2,d1
        move.l  d1,a0
        lea     (systype,pc),a1
        move.l  a1,d0
        lsr.l   #2,d0
        move.l  d0,INFO_SYSTYPE(a0)
        move.l  #68030,INFO_MCTYPE(a0)

        ; The idle task: the end of the TCB chain, never waiting
        lea     (idletcb,pc),a0
        move.l  a0,d0
        lsr.l   #2,d0
        move.l  d0,RTN_TCBLIST(a6)
        move.l  #IDLESTACK,a1
        ifd     LINUX
        clr.l   -(a1)
        pea     (idle,pc)
        move.l  (sp)+,-(a1)
        else
        clr.w   -(a1)                   ; format 0
        pea     (idle,pc)
        move.l  (sp)+,-(a1)
        move.w  #$2000,-(a1)
        endif
        lea     -60(a1),a1              ; (registers: anything)
        move.l  a1,TCB_MSP(a0)

        ; The objects: each one's hunks become a list (in place: the
        ; size word before a hunk's word 0 becomes its link), and objtab
        ; holds each one's first hunk
        lea     (khunk,pc),a0
        lea     (objtab,pc),a2
        moveq   #0,d4                   ; objects so far
        sub.l   a3,a3                   ; the last link word (none yet)
.obj:   move.l  (a0),d0
        cmp.l   #T_HUNK,d0
        bne.s   .notahunk
        lea     4(a0),a1                ; this hunk's link word
        move.l  a1,d1
        lsr.l   #2,d1
        cmp.l   #0,a3
        bne.s   .linkon
        move.l  d1,(a2,d4.l*4)          ; the object's first hunk
        bra.s   .linked
.linkon:
        move.l  d1,(a3)
.linked:
        move.l  4(a0),d0
        clr.l   (a1)
        move.l  a1,a3
        lea     8(a0,d0.l*4),a0
        bra.s   .obj
.notahunk:
        tst.l   d0
        beq.s   .objsdone
        addq.l  #4,a0                   ; T_END: the next object
        addq.l  #1,d4
        sub.l   a3,a3
        bra.s   .obj
.objsdone:

        ; Segments (config.i): each a list of objects, joined in order
        lea     (cfg_segments,pc),a0
        lea     (segtab,pc),a2
.seg:   move.l  (a0)+,d0
        cmp.l   #-2,d0
        beq.s   .segsdone
        lea     (objtab,pc),a1
        move.l  (a1,d0.l*4),(a2)+       ; the segment starts with it
.segobj:
        move.l  (a1,d0.l*4),d1          ; the object's first hunk ...
.tolast:
        lsl.l   #2,d1
        move.l  d1,a3
        move.l  (a3),d1
        bne.s   .tolast                 ; ... and its last
        move.l  (a0)+,d0
        cmp.l   #-1,d0
        beq.s   .seg
        move.l  (a1,d0.l*4),(a3)        ; joined to the next object
        bra.s   .segobj
.segsdone:

        ; Tasks (config.i)
        lea     (cfg_tasks,pc),a2
.task:  move.l  (a2)+,d6                ; id
        beq.s   .tasksdone
        move.l  (a2)+,d5                ; priority
        move.l  (a2)+,d7                ; stack size
        move.l  (a2)+,d1                ; segments
        move.l  d1,-(sp)
        bsr     getvec_z
        move.l  (sp)+,d3
        tst.l   d1
        beq     nostore
        move.l  d1,a4                   ; the segment list (BCPL)
        move.l  d1,d0
        lsl.l   #2,d0
        move.l  d0,a1
        move.l  d3,(a1)+
        lea     (segtab,pc),a3
        bra.s   .segn
.segi:  move.l  (a2)+,d0
        move.l  (a3,d0.l*4),(a1)+
.segn:  dbra    d3,.segi
        move.l  a4,d1                   ; seglist, stack, priority, id
        move.l  d7,d2
        move.l  d5,d3
        move.l  d6,d4
        bsr     newtask
        tst.l   d1
        beq     nostore
        bra.s   .task
.tasksdone:

        ; The console devices, -3 (input) and -4 (output). The drivers'
        ; vectors get their routines' addresses here, as the image is
        ; position independent
        ifd     LINUX
        lea     (lx_driver,pc),a0
        lea     (lx_dinit,pc),a1
        move.l  a1,(a0)
        lea     (lx_duninit,pc),a1
        move.l  a1,4(a0)
        move.l  a0,d0
        lsr.l   #2,d0
        lea     (dcb_conin,pc),a1
        move.l  d0,DCB_DRIVER(a1)
        lea     (dcb_conout,pc),a1
        move.l  d0,DCB_DRIVER(a1)
        else
        lea     (du_indriver,pc),a0
        lea     (du_ininit,pc),a1
        move.l  a1,(a0)
        lea     (du_uninit,pc),a1
        move.l  a1,4(a0)
        move.l  a0,d0
        lsr.l   #2,d0
        lea     (dcb_conin,pc),a1
        move.l  d0,DCB_DRIVER(a1)
        lea     (du_outdriver,pc),a0
        lea     (du_outinit,pc),a1
        move.l  a1,(a0)
        lea     (du_uninit,pc),a1
        move.l  a1,4(a0)
        move.l  a0,d0
        lsr.l   #2,d0
        lea     (dcb_conout,pc),a1
        move.l  d0,DCB_DRIVER(a1)
        endif
        lea     (dcb_conin,pc),a3
        moveq   #3,d0
        bsr     plantdev
        lea     (dcb_conout,pc),a3
        moveq   #4,d0
        bsr     plantdev
        lea     (disc_driver,pc),a0     ; the discs: -5 TRIPOS, -6 FAT
        lea     (disc_init,pc),a1
        move.l  a1,(a0)
        lea     (disc_uninit,pc),a1
        move.l  a1,4(a0)
        move.l  a0,d0
        lsr.l   #2,d0
        lea     (dcb_disc,pc),a3
        move.l  d0,DCB_DRIVER(a3)
        move.l  d0,-(sp)
        moveq   #5,d0
        bsr     plantdev
        move.l  (sp)+,d0
        lea     (dcb_fat,pc),a3
        move.l  d0,DCB_DRIVER(a3)
        moveq   #6,d0
        bsr     plantdev

        ; Start the clock and the devices' interrupts
        ifnd    LINUX
        bsr     bare_start
        else
        bsr     lx_now
        lea     (lx_lasttime,pc),a0
        move.l  d0,(a0)
        clr.l   4(a0)
        endif

        ; The first task gets the initial packet, and off we go
        move.l  (cfg_initial,pc),d1
        bsr     tcbfind
        beq     nostore
        lea     (ipkt,pc),a1
        move.l  a1,d0
        lsr.l   #2,d0
        move.l  d0,TCB_WKQ(a0)
        or.l    #S_PKT,TCB_STATE(a0)
        bra     sched_top

; plantdev: a3 = a DCB in the kernel, d0 = its slot (its id is -d0)
plantdev:
        move.l  RTN_DEVTAB(a6),d1
        lsl.l   #2,d1
        move.l  d1,a0
        move.l  a3,d1
        lsr.l   #2,d1
        move.l  d1,(a0,d0.l*4)
        neg.l   d0
        move.l  d0,DCB_ID(a3)
        clr.l   DCB_WKQ(a3)
        move.l  DCB_DRIVER(a3),d0       ; the driver's init routine
        lsl.l   #2,d0
        move.l  d0,a0
        move.l  (a0),a0
        jmp     (a0)                    ; (it returns to our caller)

nostore:
        lea     (msg_nostore,pc),a0
        bra     panic

; ---------------------------------------------------------------------
; The scheduler (PDP-11 SRCHWK). Interrupts are off. a3 = the TCB to
; search from (byte address): the first task from there down that can
; run, does. On the kernel stack.

sched_top:
        lea     ROOTNODE,a6
        move.l  RTN_TCBLIST(a6),d0
        lsl.l   #2,d0
        move.l  d0,a3
sched:
        move.l  #SYSSTACK,sp
        lea     ROOTNODE,a6
.look:  move.l  TCB_STATE(a3),d0
        btst    #1,d0                   ; held
        bne.s   .next
        move.l  d0,d1
        and.l   #S_DEAD,d1
        cmp.l   #S_DEAD,d1
        beq.s   .dead
        btst    #2,d0                   ; waiting
        bne.s   .wait
        bra     resume                  ; running or interrupted
.dead:  btst    #0,d0
        bne     activate                ; dead with a packet: start it
        bra.s   .next
.wait:  btst    #0,d0
        beq.s   .next
        bsr     nxtpkt                  ; waiting, and a packet came
        move.l  TCB_MSP(a3),a0
        move.l  d1,4(a0)                ; taskwait's result (saved d1)
        bra     resume
.next:  move.l  TCB_LINK(a3),d0
        lsl.l   #2,d0
        move.l  d0,a3
        bra.s   .look

; resume: run the task whose TCB is a3
resume:
        and.l   #~S_INT,TCB_STATE(a3)
        move.l  a3,d0
        lsr.l   #2,d0
        move.l  d0,ROOTNODE+RTN_CRNTASK
        lea     (swapto,pc),a0
        clr.l   (a0)
        move.l  TCB_MSP(a3),sp
        movem.l (sp)+,d0-d7/a0-a6
        ifd     LINUX
        rtd     #4
        else
        rte
        endif

; nxtpkt: take the first packet off a3's work queue (PDP-11 NXTPKT):
; d1 = it (BCPL). The task is no longer waiting or dead.
nxtpkt: and.l   #~S_DEAD,TCB_STATE(a3)
        move.l  TCB_WKQ(a3),d1
        move.l  d1,d0
        lsl.l   #2,d0
        move.l  d0,a0
        move.l  PKT_LINK(a0),TCB_WKQ(a3)
        bne.s   .more
        and.l   #~S_PKT,TCB_STATE(a3)
.more:  move.l  #NOTINUSE,PKT_LINK(a0)
        rts

; yield: the current task gives way, and resumes, later, by returning to
; BCPL (a2) with d1. a3 = the TCB to search from. Interrupts are off.
yield:
        ifd     LINUX
        clr.l   -(sp)
        pea     (yield_resume,pc)
        else
        clr.w   -(sp)
        pea     (yield_resume,pc)
        move.w  #$2000,-(sp)
        endif
        movem.l d0-d7/a0-a6,-(sp)
        move.l  ROOTNODE+RTN_CRNTASK,d0
        lsl.l   #2,d0
        move.l  d0,a0
        move.l  sp,TCB_MSP(a0)
        bra     sched
yield_resume:
        jmp     (a2)

; The idle task: waits for an interrupt (LINUX: polls the console and
; the clock, and switches if that made a task ready)
idle:
        ifd     LINUX
        bsr     lx_poll
        move.l  (swapto,pc),d0
        beq     idle
        move.l  d0,a3
        lea     (idle,pc),a2            ; (yield resumes at a2)
        bra     yield
        else
        stop    #$2000
        bra     idle
        endif

; ---------------------------------------------------------------------
; Task activation (PDP-11 ACTIV): a3 is a dead task with a packet. Its
; global vector is as big as the highest global any of its sections
; refers to; it and the root stack are allocated and the globals set,
; then START(packet) is called. On the kernel stack, interrupts off.

activate:
        bsr     nxtpkt
        move.l  d1,d7                   ; the packet
        move.l  TCB_SEGLIST(a3),d0
        lsl.l   #2,d0
        move.l  d0,a4                   ; the segment list
        moveq   #0,d6                   ; the highest global
        move.l  (a4),d5
        moveq   #1,d4
.segs:  cmp.l   d5,d4
        bgt.s   .sized
        move.l  (a4,d4.l*4),d0
.sects: tst.l   d0
        beq.s   .nextseg
        lsl.l   #2,d0
        move.l  d0,a0
        move.l  4(a0),d1                ; size of the section
        move.l  (a0,d1.l*4),d1          ; its last word: maxg
        cmp.l   d1,d6
        bge.s   .notmore
        move.l  d1,d6
.notmore:
        move.l  (a0),d0
        bra.s   .sects
.nextseg:
        addq.l  #1,d4
        bra.s   .segs
.sized:
        move.l  d6,d1                   ; the global vector, zeroed
        bsr     getvec_z
        tst.l   d1
        beq     .fail
        move.l  d1,TCB_GBASE(a3)
        lsl.l   #2,d1
        move.l  d1,a5
        move.l  d6,(a5)
        move.l  a3,d0
        lsr.l   #2,d0
        move.l  d0,G_TCB*4(a5)
        move.l  TCB_TASKID(a3),G_TASKID*4(a5)
        move.l  TCB_STSIZ(a3),d1        ; the root stack, zeroed
        bsr     getvec_z
        tst.l   d1
        beq     .fail
        move.l  d1,TCB_SBASE(a3)
        move.l  d1,G_STACKBASE*4(a5)
        move.l  d1,d0
        lsl.l   #2,d0
        move.l  d0,a1
        move.l  #-1,CO_CLLR(a1)         ; the root coroutine
        add.l   TCB_STSIZ(a3),d1
        sub.l   #STACKMARGIN,d1
        move.l  d1,CO_SEND(a1)
        move.l  #MSTKWORDS,d1           ; the machine stack
        bsr     getvec_k
        tst.l   d1
        beq     .fail
        move.l  d1,TCB_MSTK(a3)
        moveq   #1,d4                   ; the globals
.glob:  cmp.l   (a4),d4
        bgt.s   .globbed
        move.l  (a4,d4.l*4),d1
        bsr     globin_k
        addq.l  #1,d4
        bra.s   .glob
.globbed:
        move.l  a3,d0
        lsr.l   #2,d0
        move.l  d0,ROOTNODE+RTN_CRNTASK
        move.l  TCB_MSTK(a3),d0
        add.l   #MSTKWORDS,d0
        lsl.l   #2,d0
        move.l  d0,sp
        move.l  TCB_SBASE(a3),d0
        lsl.l   #2,d0
        move.l  d0,a0
        lea     COFRAME*4(a0),a0        ; START's frame
        sub.l   a4,a4
        move.l  d7,d1
        move.l  G_START*4(a5),a1
        lea     (task_end,pc),a2
        ifnd    LINUX
        move.w  #$2000,sr
        endif
        jmp     (a1)
.fail:  ; not enough store: give up (the packet is lost), and leave it
        ; dead
        bsr     freetask
        lea     (msg_activate,pc),a0
        bsr     kputs
        move.l  TCB_TASKID(a3),d0
        bsr     kputn
        moveq   #10,d0
        bsr     kputc
        bra     sched_top

; START has returned (or stop was called on the root stack): the task
; is dead (PDP-11 DEACT); its stacks and globals go.
task_end:
        bsr     ioff
        lea     ROOTNODE,a6
        move.l  RTN_CRNTASK(a6),d0
        lsl.l   #2,d0
        move.l  d0,a3
        move.l  #SYSSTACK,sp
        or.l    #S_DEAD,TCB_STATE(a3)
        bsr     freetask
        bra     sched                   ; on down from it

; freetask: free a3's root stack, global vector and machine stack
freetask:
        move.l  TCB_SBASE(a3),d1
        bsr     freevec_k
        move.l  TCB_GBASE(a3),d1
        bsr     freevec_k
        move.l  TCB_MSTK(a3),d1
        bsr     freevec_k
        clr.l   TCB_SBASE(a3)
        clr.l   TCB_GBASE(a3)
        clr.l   TCB_MSTK(a3)
        rts

; ---------------------------------------------------------------------
; Interrupts off and on. BCPL always runs with them on; under LINUX
; there are none.

ioff:
        ifnd    LINUX
        move.w  #$2700,sr
        endif
        rts
ion:
        ifnd    LINUX
        move.w  #$2000,sr
        endif
        rts

; Return to BCPL, interrupts back on, result d1
kret:   bsr     ion
        jmp     (a2)

; Error return: result2 := d0, result 0
kerr:   move.l  d0,G_RESULT2*4(a5)
        moveq   #0,d1
        bra     kret

; tcbfind: d1 = a task id; a0 = its TCB, or 0 (Z set)
tcbfind:
        move.l  ROOTNODE+RTN_TASKTAB,d0
        lsl.l   #2,d0
        move.l  d0,a0
        tst.l   d1
        ble.s   .bad
        cmp.l   (a0),d1
        bgt.s   .bad
        move.l  (a0,d1.l*4),d0
        lsl.l   #2,d0
        move.l  d0,a0
        rts
.bad:   sub.l   a0,a0
        move.l  a0,d0                   ; (sets Z)
        rts

; dcbfind: d1 = a device id (< -1); a0 = its DCB, or 0 (Z set)
dcbfind:
        move.l  ROOTNODE+RTN_DEVTAB,d0
        lsl.l   #2,d0
        move.l  d0,a0
        move.l  d1,d0
        neg.l   d0
        ble.s   .bad
        cmp.l   (a0),d0
        bgt.s   .bad
        move.l  (a0,d0.l*4),d0
        lsl.l   #2,d0
        move.l  d0,a0
        rts
.bad:   sub.l   a0,a0
        move.l  a0,d0
        rts

; crntcb: a0 = the current task's TCB
crntcb: move.l  ROOTNODE+RTN_CRNTASK,d0
        lsl.l   #2,d0
        move.l  d0,a0
        rts

; ---------------------------------------------------------------------
; Packets

; movpkt (PDP-11 MOVPKT): put packet a1 (byte address) on the end of task
; d2's work queue, recording d3 as where it came from. If that task is
; at least as important as the current one, it's noted in swapto (the
; most important such task wins). d0 = 0 if there's no such task;
; otherwise a0 = its TCB. Uses d0, d1, a0, a1.
movpkt:
        move.l  d2,d1
        bsr     tcbfind
        beq.s   .bad
        move.l  d3,PKT_ID(a1)
        clr.l   PKT_LINK(a1)
        or.l    #S_PKT,TCB_STATE(a0)
        move.l  a1,d1
        lsr.l   #2,d1                   ; the packet (BCPL)
        move.l  a0,-(sp)
        lea     TCB_WKQ(a0),a0          ; to the end of the queue
.end:   move.l  (a0),d0
        beq.s   .append
        lsl.l   #2,d0
        move.l  d0,a0                   ; (PKT_LINK is word 0)
        bra.s   .end
.append:
        move.l  d1,(a0)
        move.l  (sp)+,a0                ; the task
        move.l  TCB_PRI(a0),d1
        move.l  ROOTNODE+RTN_CRNTASK,d0
        lsl.l   #2,d0
        move.l  d0,a1
        cmp.l   TCB_PRI(a1),d1
        blt.s   .noswap                 ; less important than the current
        move.l  (swapto,pc),d0
        beq.s   .swap
        move.l  d0,a1
        cmp.l   TCB_PRI(a1),d1
        ble.s   .noswap                 ; something more important is due
.swap:  lea     (swapto,pc),a1
        move.l  a0,(a1)
.noswap:
        moveq   #1,d0
        rts
.bad:   moveq   #0,d0
        rts

; qpkt(pkt) (PDP-11 QPKT): to a task (id > 0), the clock (-1) or a
; device (< -1). Its id becomes the sender's. 0 if there's no such task
; or device.
        cnop    0,4
        dc.b    7,"qpkt   "
qpkt:
        bsr     ioff
        move.l  d1,d0
        lsl.l   #2,d0
        move.l  d0,a1                   ; the packet
        cmp.l   #NOTINUSE,PKT_LINK(a1)
        bne     .inuse
        bsr     crntcb
        move.l  TCB_TASKID(a0),d3       ; the sender
        move.l  PKT_ID(a1),d2           ; the destination
        cmp.l   #-1,d2
        bgt.s   .task
        blt     .device

        ; The clock: the packet goes on the clock queue, at the right
        ; place: each packet's res1 is its delay after the one before
        move.l  d3,PKT_ID(a1)
        move.l  PKT_ARG1(a1),d0
        move.l  d0,PKT_RES1(a1)
        ble.s   .now
        lea     ROOTNODE+RTN_CLWKQ,a0
.clk:   move.l  a0,a3                   ; the link to change
        move.l  (a0),d0
        beq.s   .clkins
        lsl.l   #2,d0
        move.l  d0,a0
        move.l  PKT_RES1(a0),d0
        cmp.l   PKT_RES1(a1),d0
        bge.s   .clkbefore
        sub.l   d0,PKT_RES1(a1)
        bra.s   .clk
.clkbefore:
        move.l  PKT_RES1(a1),d0         ; it goes before a0
        sub.l   d0,PKT_RES1(a0)
.clkins:
        move.l  (a3),PKT_LINK(a1)
        move.l  a1,d0
        lsr.l   #2,d0
        move.l  d0,(a3)
        bra     kret                    ; (d1 = the packet)
.now:   move.l  d3,d2                   ; no delay: straight back
        moveq   #-1,d3
        bsr     movpkt
        lea     (swapto,pc),a0
        clr.l   (a0)
        bra     kret

.task:  move.l  d1,-(sp)
        bsr     movpkt
        move.l  (sp)+,d1
        tst.l   d0
        beq.s   .badid
        move.l  (swapto,pc),d0
        beq     kret
        move.l  d0,a3
        bra     yield                   ; it runs first

.device:
        move.l  d1,d4
        move.l  d2,d1
        bsr     dcbfind
        beq.s   .badid
        move.l  a0,a3
        move.l  d3,PKT_ID(a1)
        clr.l   PKT_LINK(a1)
        lea     DCB_WKQ(a3),a0
        tst.l   (a0)
        bne.s   .devend
        move.l  d4,(a0)                 ; an empty queue: start it
        move.l  a2,-(sp)
        move.l  DCB_START(a3),a0
        jsr     (a0)
        move.l  (sp)+,a2
        bsr     crntcb                  ; (a device that finished at once
        cmp.l   (swapto,pc),a0          ; sent it back to us: no need
        bne.s   .devret                 ; to switch)
        lea     (swapto,pc),a0
        clr.l   (a0)
.devret:
        move.l  d4,d1
        bra     kret
.devend:
        move.l  (a0),d0
        beq.s   .devapp
        lsl.l   #2,d0
        move.l  d0,a0
        bra.s   .devend
.devapp:
        move.l  d4,(a0)
        move.l  d4,d1
        bra     kret

.badid: move.l  #E_BADID,d0
        bra     kerr
.inuse: move.l  #E_PKTINUSE,d1
        moveq   #0,d2
        bsr     abort_k
        move.l  #E_PKTINUSE,d0
        bra     kerr

; taskwait() (PDP-11 TASKWAIT): wait for a packet, and return it
        cnop    0,4
        dc.b    7,"taskwai"
taskwait:
        bsr     ioff
        bsr     crntcb
        or.l    #S_WAIT,TCB_STATE(a0)
        move.l  a0,a3
        moveq   #0,d1
        bra     yield

; dqpkt(id, pkt) (PDP-11 DQPKT): take a packet back off the queue of the
; task or device it was sent to, or failing that the current task's.
; Returns the id of the queue it was on, or 0.
        cnop    0,4
        dc.b    7,"dqpkt  "
dqpkt:
        bsr     ioff
        move.l  ARG2(a0),d6             ; the packet
        move.l  d1,d5                   ; the id
        cmp.l   #-1,d1
        bgt.s   .task
        beq.s   .clock
        bsr     dcbfind                 ; a device
        beq     .badid
        move.l  a0,a3
        lea     DCB_WKQ(a3),a1
        bsr     .search
        beq.s   .tryown
        ; on a device queue: if it's the head, stop the device, and
        ; start it again on the next packet
        move.l  d6,d0
        lsl.l   #2,d0
        move.l  d0,a1                   ; the packet
        move.l  d5,PKT_ID(a1)
        cmp.l   DCB_WKQ(a3),d6
        bne.s   .devnothead
        move.l  a2,-(sp)
        move.l  DCB_STOP(a3),a0
        jsr     (a0)
        move.l  d6,d0
        lsl.l   #2,d0
        move.l  d0,a1
        move.l  PKT_LINK(a1),DCB_WKQ(a3)
        beq.s   .devdone
        move.l  DCB_WKQ(a3),d0
        lsl.l   #2,d0
        move.l  d0,a1
        move.l  DCB_START(a3),a0
        jsr     (a0)
.devdone:
        move.l  (sp)+,a2
        bra.s   .found
.devnothead:
        move.l  PKT_LINK(a1),(a6)
        bra.s   .found
.clock: lea     ROOTNODE+RTN_CLWKQ,a1
        sub.l   a3,a3
        bsr     .search
        beq.s   .tryown
        move.l  d6,d0
        lsl.l   #2,d0
        move.l  d0,a1
        move.l  d5,PKT_ID(a1)
        move.l  PKT_LINK(a1),d0         ; the next one's delay grows
        beq.s   .clkunlink
        lsl.l   #2,d0
        move.l  d0,a0
        move.l  PKT_RES1(a1),d0
        add.l   d0,PKT_RES1(a0)
.clkunlink:
        move.l  PKT_LINK(a1),(a6)
        bra.s   .found
.task:  bsr     tcbfind
        beq.s   .badid
        bra.s   .ontask
.tryown:
        bsr     crntcb
        cmp.l   a0,a3
        beq.s   .notfound
        move.l  TCB_TASKID(a0),d5
.ontask:
        move.l  a0,a3
        lea     TCB_WKQ(a3),a1
        bsr     .search
        beq.s   .tryown
        move.l  d6,d0
        lsl.l   #2,d0
        move.l  d0,a1
        move.l  PKT_LINK(a1),(a6)
        bsr     crntcb
        cmp.l   a0,a3
        beq.s   .own
        move.l  d5,PKT_ID(a1)
.own:   tst.l   TCB_WKQ(a3)
        bne.s   .found
        and.l   #~S_PKT,TCB_STATE(a3)
.found: move.l  d6,d0
        lsl.l   #2,d0
        move.l  d0,a1
        move.l  #NOTINUSE,PKT_LINK(a1)
        move.l  d5,d1
        bra     kret
.notfound:
        move.l  #E_DQPKT,d0
        bra     kerr
.badid: move.l  #E_BADID,d0
        bra     kerr

; .search: find packet d6 on the queue whose head word is at a1; Z clear
; if found, with a6 = the word that points at it
.search:
        move.l  a1,a6
.slook: move.l  (a6),d0
        beq.s   .snot
        cmp.l   d0,d6
        beq.s   .sfound
        lsl.l   #2,d0
        move.l  d0,a6
        bra.s   .slook
.sfound:
        moveq   #1,d0
        rts
.snot:  moveq   #0,d0
        rts

; ---------------------------------------------------------------------
; Tasks

; newtask: d1 = segment list, d2 = stack size, d3 = priority, d4 = the
; id wanted (0: the first free one). Returns d1 = the id, or 0 with d0
; = the fault. Interrupts off. (createtask, and the boot)
newtask:
        tst.l   d3
        ble     .badpri
        movem.l d1-d4,-(sp)
        move.l  #TCB_UPB,d1
        bsr     getvec_z
        tst.l   d1
        beq     .nostore
        move.l  d1,d5                   ; the TCB (BCPL)
        movem.l (sp)+,d1-d4
        move.l  d5,d0
        lsl.l   #2,d0
        move.l  d0,a1
        move.l  d1,TCB_SEGLIST(a1)
        move.l  d2,TCB_STSIZ(a1)
        move.l  d3,TCB_PRI(a1)
        move.l  #S_DEAD,TCB_STATE(a1)
        move.l  ROOTNODE+RTN_TASKTAB,d0 ; a slot in the task table
        lsl.l   #2,d0
        move.l  d0,a0
        tst.l   d4
        bne.s   .given
        moveq   #1,d4
.free:  cmp.l   (a0),d4
        bgt     .full
        tst.l   (a0,d4.l*4)
        beq.s   .slot
        addq.l  #1,d4
        bra.s   .free
.given: cmp.l   (a0),d4
        bgt     .full
        tst.l   (a0,d4.l*4)
        bne     .full
.slot:  move.l  d4,TCB_TASKID(a1)
        ; Into the priority chain (no two tasks share a priority)
        lea     ROOTNODE+RTN_TCBLIST,a3
.chain: move.l  (a3),d0
        lsl.l   #2,d0
        exg     d0,a3
        move.l  TCB_PRI(a3),d1
        exg     d0,a3
        cmp.l   d1,d3
        beq.s   .samepri
        bgt.s   .insert
        move.l  d0,a3                   ; (TCB_LINK is word 0)
        bra.s   .chain
.insert:
        move.l  (a3),TCB_LINK(a1)
        move.l  d5,(a3)
        move.l  d5,(a0,d4.l*4)          ; the task table
        move.l  d4,d1
        rts
.samepri:
        move.l  d5,d1
        bsr     freevec_k
        move.l  #E_BADPRI,d0
        moveq   #0,d1
        rts
.full:  move.l  d5,d1
        bsr     freevec_k
        move.l  #E_TASKTABFULL,d0
        moveq   #0,d1
        rts
.nostore:
        movem.l (sp)+,d1-d4
        move.l  #E_NOSTORE,d0
        moveq   #0,d1
        rts
.badpri:
        move.l  #E_BADPRI,d0
        moveq   #0,d1
        rts

; createtask(seglist, stsize, pri) (PDP-11 CRTASK): the segment list is
; copied. Returns the new task's id, or 0.
        cnop    0,4
        dc.b    7,"createt"
createtask:
        bsr     ioff
        move.l  a2,-(sp)
        move.l  ARG2(a0),-(sp)          ; stack size
        move.l  ARG3(a0),-(sp)          ; priority
        lsl.l   #2,d1
        move.l  d1,a3                   ; the segment list, copied
        move.l  (a3),d1
        bsr     getvec_k
        tst.l   d1
        beq.s   .nostore
        move.l  d1,d7
        lsl.l   #2,d1
        move.l  d1,a1
        move.l  (a3),d0
.copy:  move.l  (a3)+,(a1)+
        dbra    d0,.copy
        move.l  d7,d1
        move.l  (sp)+,d3
        move.l  (sp)+,d2
        moveq   #0,d4
        bsr     newtask
        move.l  (sp)+,a2
        tst.l   d1
        bne     kret
        move.l  d0,-(sp)
        move.l  d7,d1
        bsr     freevec_k
        move.l  (sp)+,d0
        bra     kerr
.nostore:
        addq.l  #8,sp
        move.l  (sp)+,a2
        move.l  #E_NOSTORE,d0
        bra     kerr

; deletetask(id) (PDP-11 DELTSK): only a dead task, or the current one,
; with no packets. Deleting the current task doesn't return.
        cnop    0,4
        dc.b    7,"deletet"
deletetask:
        bsr     ioff
        move.l  d1,d4
        bsr     tcbfind
        beq     .badid
        move.l  a0,a3
        btst    #0,TCB_STATE+3(a3)      ; packets?
        bne.s   .cant
        bsr     crntcb
        cmp.l   a0,a3
        beq.s   .ok
        cmp.l   #S_DEAD,TCB_STATE(a3)   ; dead, and not held
        bne.s   .cant
.ok:    move.l  ROOTNODE+RTN_TASKTAB,d0 ; out of the table
        lsl.l   #2,d0
        move.l  d0,a0
        clr.l   (a0,d4.l*4)
        move.l  a3,d1                   ; out of the chain
        lsr.l   #2,d1
        lea     ROOTNODE+RTN_TCBLIST,a0
.chain: move.l  (a0),d0
        cmp.l   d0,d1
        beq.s   .unlink
        lsl.l   #2,d0
        move.l  d0,a0
        bra.s   .chain
.unlink:
        move.l  TCB_LINK(a3),(a0)
        move.l  a0,d6                   ; (the one before it)
        move.l  TCB_SEGLIST(a3),d1
        bsr     freevec_k
        bsr     crntcb
        cmp.l   a0,a3
        beq.s   .self
        move.l  a3,d1
        lsr.l   #2,d1
        bsr     freevec_k
        moveq   #-1,d1
        bra     kret
.self:  move.l  #SYSSTACK,sp            ; free everything, and on
        bsr     freetask
        move.l  TCB_LINK(a3),d7
        move.l  a3,d1
        lsr.l   #2,d1
        bsr     freevec_k
        move.l  d7,d0
        lsl.l   #2,d0
        move.l  d0,a3
        bra     sched
.cant:  move.l  #E_NOTDELTASK,d0
        bra     kerr
.badid: move.l  #E_BADID,d0
        bra     kerr

; changepri(id, pri) (PDP-11 CHNGPRI): move the task in the chain. Then
; the most important task that can run, does.
        cnop    0,4
        dc.b    7,"changep"
changepri:
        bsr     ioff
        move.l  ARG2(a0),d3
        ble     .badpri
        bsr     tcbfind
        beq     .badid
        move.l  a0,a3
        move.l  a3,d5
        lsr.l   #2,d5                   ; (BCPL)
        lea     ROOTNODE+RTN_TCBLIST,a1 ; is the priority free?
.check: move.l  (a1),d0
        lsl.l   #2,d0
        move.l  d0,a1
        cmp.l   TCB_PRI(a1),d3
        bne.s   .notsame
        cmp.l   a1,a3
        beq.s   .unchanged              ; its own: nothing to do
        bra.s   .badpri
.notsame:
        tst.l   TCB_PRI(a1)
        bne.s   .check
        lea     ROOTNODE+RTN_TCBLIST,a0 ; out of the chain
.find:  move.l  (a0),d0
        cmp.l   d0,d5
        beq.s   .unlink
        lsl.l   #2,d0
        move.l  d0,a0
        bra.s   .find
.unlink:
        move.l  TCB_LINK(a3),(a0)
        move.l  d3,TCB_PRI(a3)          ; and back in
        lea     ROOTNODE+RTN_TCBLIST,a0
.place: move.l  (a0),d0
        lsl.l   #2,d0
        exg     d0,a0
        move.l  TCB_PRI(a0),d1
        exg     d0,a0
        cmp.l   d1,d3
        bgt.s   .insert
        move.l  d0,a0
        bra.s   .place
.insert:
        move.l  (a0),TCB_LINK(a3)
        move.l  d5,(a0)
        moveq   #-1,d1
        bra     yield_top
.unchanged:
        moveq   #-1,d1
        bra     kret
.badpri:
        move.l  #E_BADPRI,d0
        bra     kerr
.badid: move.l  #E_BADID,d0
        bra     kerr

; yield_top: give way to the most important task that can run
yield_top:
        move.l  ROOTNODE+RTN_TCBLIST,d0
        lsl.l   #2,d0
        move.l  d0,a3
        bra     yield

; hold(id), release(id) (PDP-11 HOLD, RELEASE)
        cnop    0,4
        dc.b    7,"hold   "
hold:
        bsr     ioff
        bsr     tcbfind
        beq.s   .badid
        btst    #1,TCB_STATE+3(a0)
        bne.s   .held
        or.l    #S_HOLD,TCB_STATE(a0)
        moveq   #-1,d1
        bra     yield_top
.held:  move.l  #E_HELD,d0
        bra     kerr
.badid: move.l  #E_BADID,d0
        bra     kerr

        cnop    0,4
        dc.b    7,"release"
release:
        bsr     ioff
        bsr     tcbfind
        beq.s   .badid
        and.l   #~S_HOLD,TCB_STATE(a0)
        moveq   #-1,d1
        bra     yield_top
.badid: move.l  #E_BADID,d0
        bra     kerr

; setflags(id, flags): OR them into the task's flags
        cnop    0,4
        dc.b    7,"setflag"
setflags:
        bsr     ioff
        move.l  ARG2(a0),d4
        bsr     tcbfind
        beq.s   .badid
        or.l    d4,TCB_FLAGS(a0)
        moveq   #-1,d1
        bra     kret
.badid: move.l  #E_BADID,d0
        bra     kerr

; testflags(flags): which of these flags of the current task were set;
; they're cleared. TRUE if any were; result2 = those that were.
        cnop    0,4
        dc.b    7,"testfla"
testflags:
        bsr     ioff
        bsr     crntcb
        move.l  TCB_FLAGS(a0),d0
        and.l   d1,d0                   ; the ones set
        not.l   d1
        and.l   d1,TCB_FLAGS(a0)
        move.l  d0,G_RESULT2*4(a5)
        sne     d1
        extb.l  d1                      ; TRUE (-1) or FALSE
        bra     kret

; ---------------------------------------------------------------------
; Devices

; createdev(dcb) (PDP-11 CRDEV): into the first free slot from 2 (slot 1
; is the clock); the driver's init routine is called. Returns the id.
        cnop    0,4
        dc.b    7,"created"
createdev:
        bsr     ioff
        move.l  d1,d0
        lsl.l   #2,d0
        move.l  d0,a3                   ; the DCB
        move.l  ROOTNODE+RTN_DEVTAB,d0
        lsl.l   #2,d0
        move.l  d0,a0
        moveq   #2,d0
.free:  cmp.l   (a0),d0
        bgt.s   .full
        tst.l   (a0,d0.l*4)
        beq.s   .slot
        addq.l  #1,d0
        bra.s   .free
.slot:  move.l  a2,-(sp)
        move.l  d0,-(sp)
        bsr     plantdev
        move.l  (sp)+,d1
        neg.l   d1
        move.l  (sp)+,a2
        bra     kret
.full:  move.l  #E_DEVTABFULL,d0
        bra     kerr

; deletedev(id) (PDP-11 DELDEV): its queue must be empty. Returns the DCB.
        cnop    0,4
        dc.b    7,"deleted"
deletedev:
        bsr     ioff
        move.l  d1,d4
        bsr     dcbfind
        beq.s   .badid
        move.l  a0,a3
        tst.l   DCB_WKQ(a3)
        bne.s   .busy
        move.l  ROOTNODE+RTN_DEVTAB,d0
        lsl.l   #2,d0
        move.l  d0,a0
        neg.l   d4
        clr.l   (a0,d4.l*4)
        move.l  a2,-(sp)
        move.l  DCB_DRIVER(a3),d0
        lsl.l   #2,d0
        move.l  d0,a0
        move.l  4(a0),a0                ; uninit
        jsr     (a0)
        move.l  (sp)+,a2
        move.l  a3,d1
        lsr.l   #2,d1
        bra     kret
.busy:  move.l  #E_NOTDELDEV,d0
        bra     kerr
.badid: move.l  #E_BADID,d0
        bra     kerr

; dev_done: device a3 has finished its head packet: it goes back to the
; task that sent it, from the device. a1 = the next packet, or 0 (Z).
; Interrupts off. Uses d0-d3, a0, a1.
dev_done:
        move.l  DCB_WKQ(a3),d0
        lsl.l   #2,d0
        move.l  d0,a1
        move.l  PKT_LINK(a1),DCB_WKQ(a3)
        move.l  PKT_ID(a1),d2
        move.l  DCB_ID(a3),d3
        bsr     movpkt
        move.l  DCB_WKQ(a3),d0
        lsl.l   #2,d0
        move.l  d0,a1
        rts

; ---------------------------------------------------------------------
; The clock: called 50 times a second. The time goes on, and packets on
; the clock queue whose time has come go back.

clock_tick:
        lea     ROOTNODE,a0
        addq.l  #1,RTN_TICKS(a0)
        cmp.l   #TICKSPERMIN,RTN_TICKS(a0)
        blo.s   .q
        clr.l   RTN_TICKS(a0)
        addq.l  #1,RTN_MINS(a0)
        cmp.l   #MINSPERDAY,RTN_MINS(a0)
        blo.s   .q
        clr.l   RTN_MINS(a0)
        addq.l  #1,RTN_DAYS(a0)
.q:     move.l  ROOTNODE+RTN_CLWKQ,d0
        beq.s   .done
        lsl.l   #2,d0
        move.l  d0,a1
        subq.l  #1,PKT_RES1(a1)
        bgt.s   .done
.expired:
        move.l  PKT_LINK(a1),ROOTNODE+RTN_CLWKQ
        move.l  PKT_ID(a1),d2
        moveq   #-1,d3
        bsr     movpkt
        move.l  ROOTNODE+RTN_CLWKQ,d0
        beq.s   .done
        lsl.l   #2,d0
        move.l  d0,a1
        tst.l   PKT_RES1(a1)
        ble.s   .expired
.done:  rts

; ---------------------------------------------------------------------
; The console devices: -3 reads characters (act.ttyin: res1 := the
; character), -4 writes them (act.ttyout: arg1). The drivers are in the
; layer below.

        cnop    0,4
dcb_conin:
        dc.l    0,0,0,0,0,0,0,0,0       ; (DCB_DRIVER set at boot)
dcb_conout:
        dc.l    0,0,0,0,0,0,0,0,0

; The discs (-5, -6): one 512-byte block per packet, done at once
; (polled PIO on the board; a file under LINUX), so the start routine
; finishes the packet itself. Block numbers count from the start of the
; partition. -5 (unit 0) is the TRIPOS partition (BARE: the first MBR
; partition of type $7F; LINUX: the file tripos.disc); -6 (unit 1) the
; FAT one (BARE: the first of type $01 $04 $06 $0B $0C $0E; LINUX: the
; file fat.disc).

        cnop    0,4
dcb_disc:
        dc.l    0,0,0,0,0,0,0,0,0,0
dcb_fat:
        dc.l    0,0,0,0,0,0,0,0,1,0
disc_driver:
        dc.l    0,0

disc_init:
        lea     (disc_start,pc),a0
        move.l  a0,DCB_START(a3)
        lea     (disc_stop,pc),a0
        move.l  a0,DCB_STOP(a3)
        bra     sys_discinit            ; sets DCB_BASE and DCB_SIZE
disc_stop:
disc_uninit:
        rts

; disc_start: a1 = the packet, a3 = the DCB
disc_start:
        move.l  PKT_TYPE(a1),d0
        clr.l   PKT_RES2(a1)
        cmp.l   #DISC_SIZE,d0
        bne.s   .xfer
        move.l  DCB_SIZE(a3),PKT_RES1(a1)
        bra.s   .done
.xfer:  move.l  PKT_ARG2(a1),d1         ; the block
        tst.l   DCB_SIZE(a3)
        beq.s   .notmounted
        cmp.l   DCB_SIZE(a3),d1
        bhs.s   .bad                    ; (unsigned: negative too)
        move.l  PKT_ARG1(a1),d2
        lsl.l   #2,d2
        move.l  d2,a0                   ; the buffer
        add.l   DCB_BASE(a3),d1         ; the sector
        movem.l a1/a3,-(sp)
        cmp.l   #DISC_WRITE,d0
        beq.s   .write
        bsr     sys_discread
        bra.s   .xferred
.write: bsr     sys_discwrite
.xferred:
        movem.l (sp)+,a1/a3
        tst.l   d0
        bne.s   .bad
        move.l  #-1,PKT_RES1(a1)        ; TRUE
        bra.s   .done
.notmounted:
        clr.l   PKT_RES1(a1)
        move.l  #E_NOTMOUNTED,PKT_RES2(a1)
        bra.s   .done
.bad:   clr.l   PKT_RES1(a1)
        move.l  #E_DISCIO,PKT_RES2(a1)
.done:  bra     dev_done

; ---------------------------------------------------------------------
; Unset globals, aborts, exceptions

; A call of global 0 or of one never set: the jmp at address 0 comes
; here, with a2 = the caller's return address
unset_global:
        move.l  a2,d2
        move.l  #E_UNSETGLOBAL,d1
        bsr     abort_k
        moveq   #0,d1
        bra     kret

; abort(code, arg): DEBUG, standalone (or, with no DEBUG task, a report),
; then hold the task or go on; if it's released, abort returns 0
        cnop    0,4
        dc.b    7,"abort  "
abort:
        move.l  ARG2(a0),d2
        bsr     abort_k
        moveq   #0,d1
        bra     kret

; abort_k: d1 = code, d2 = arg. A subroutine: the registers are saved in
; deb_pkt, DEBUG is called, and abort_k returns with them as they were
; (or as DEBUG left them) and the interrupts as they were; or, if the
; task is to be held, it is, and abort_k returns when it's released
; (with the interrupts on).
abort_k:
        move.l  a6,-(sp)
        lea     (deb_pkt,pc),a6
        movem.l d0-d7/a0-a5,DEB_D0(a6)
        move.l  (sp)+,DEB_A6(a6)
        move.l  sp,DEB_A7(a6)
        move.l  a2,DEB_PC(a6)           ; (where BCPL will go on)
        moveq   #0,d0
        ifnd    LINUX
        move.w  sr,d0
        endif
        move.l  d0,DEB_SR(a6)
        bsr     ioff
        clr.l   DEB_VEC(a6)
        move.l  #1,DEB_MODE(a6)
        move.l  d1,DEB_CODE(a6)
        move.l  d2,DEB_ARG(a6)
        bsr     crntcb
        move.l  TCB_TASKID(a0),DEB_TASK(a6)
        bsr     deb_call
        bsr     deb_after
        lea     (deb_pkt,pc),a6
        tst.l   d0
        bne.s   .hold
        ifnd    LINUX
        move.w  DEB_SR+2(a6),sr
        endif
        movem.l DEB_D0(a6),d0-d7/a0-a5
        move.l  DEB_A6(a6),a6
        rts
.hold:  movem.l DEB_D0(a6),d0-d7/a0-a5
        move.l  DEB_A6(a6),a6
        bra     deb_holdme

; deb_holdme: hold the current task, as if called (the return address is
; on top of the stack); when it's released, return there with every
; register as it was
deb_holdme:
        movem.l d0-d1/a0/a2-a3,-(sp)
        lea     (.back,pc),a2
        bsr     ioff
        bsr     crntcb
        or.l    #S_HOLD,TCB_STATE(a0)
        moveq   #0,d1
        bra     yield_top
.back:  movem.l (sp)+,d0-d1/a0/a2-a3
        rts

; deb_call: call DEBUG's START(deb_pkt), standalone: on its own stack,
; with its global vector, interrupts off. d1 = START's result, or -1 if
; there's no DEBUG task. Every register but sp may change.
deb_call:
        move.l  ROOTNODE+RTN_DEBTASK,d0
        beq.s   .none
        lsl.l   #2,d0
        move.l  d0,a0
        move.l  TCB_GBASE(a0),d0
        beq.s   .none
        lsl.l   #2,d0
        move.l  d0,a5
        move.l  G_START*4(a5),d0
        beq.s   .none
        move.l  d0,a1
        move.l  (deb_sstk,pc),d0
        beq.s   .none
        lsl.l   #2,d0
        move.l  d0,a0
        sub.l   a4,a4
        lea     (deb_pkt,pc),a2
        move.l  a2,d1
        lsr.l   #2,d1
        lea     (.ret,pc),a2
        jmp     (a1)
.ret:   rts
.none:  moveq   #-1,d1
        rts

; deb_after: d1 = DEBUG's result (a task to hold; 0 to go on; -1: there
; was no DEBUG, so report it and hold the task). After a breakpoint, the
; trapped instruction is stepped over. d0 = 1: hold the current task (it
; has been marked held), 0: go on. a6 = deb_pkt.
deb_after:
        lea     (deb_pkt,pc),a6
        cmp.l   #-1,d1
        bne.s   .debugged
        bsr     deb_report
        bra.s   .holdme
.debugged:
        cmp.l   #2,DEB_MODE(a6)
        bne.s   .notbpt
        move.l  d1,-(sp)
        bsr     deb_step
        move.l  (sp)+,d1
        tst.l   d0
        bne.s   .holdme                 ; it can't go on
.notbpt:
        tst.l   d1
        beq.s   .zero
        move.l  d1,-(sp)                ; hold task d1
        bsr     tcbfind
        beq.s   .nf
        or.l    #S_HOLD,TCB_STATE(a0)
.nf:    move.l  (sp)+,d1
        cmp.l   DEB_TASK(a6),d1
        bne.s   .go
        moveq   #1,d0                   ; that's the current task
        rts
.zero:  cmp.l   #1,DEB_MODE(a6)
        bne.s   .go
        cmp.l   #E_EXCEPTION,DEB_CODE(a6)
        bne.s   .go
        tst.l   DEB_VEC(a6)
        bne.s   .holdme                 ; an exception: it can't go on
.go:    moveq   #0,d0
        rts
.holdme:
        bsr     crntcb
        or.l    #S_HOLD,TCB_STATE(a0)
        moveq   #1,d0
        rts

; deb_step: after a breakpoint, step over the trap at DEB_PC. DEBUG has
; put the original word in DEB_CODE. A function's first instruction
; (move.l a4,(a0)) is done here and the breakpoint stays; anything else
; has its word put back (the breakpoint is set again when DEBUG next
; continues). d0 = 0, or 1 if it can't go on. a6 = deb_pkt.
deb_step:
        move.l  DEB_PC(a6),a0
        cmp.w   #INSTR_BPT,(a0)
        bne.s   .ok                     ; gone: just go on
        move.l  DEB_CODE(a6),d0
        swap    d0
        cmp.w   #INSTR_BPT,d0
        beq.s   .cant                   ; DEBUG didn't know it
        cmp.w   #INSTR_ENTRY,d0
        bne.s   .putback
        move.l  DEB_A0(a6),a1
        move.l  DEB_A4(a6),(a1)
        addq.l  #2,DEB_PC(a6)
.ok:    moveq   #0,d0
        rts
.putback:
        move.l  DEB_CODE(a6),(a0)
        bra.s   .ok
.cant:  moveq   #1,d0
        rts

; deb_report: no DEBUG task: say what happened
deb_report:
        cmp.l   #1,DEB_MODE(a6)
        bne.s   .abort
        cmp.l   #E_EXCEPTION,DEB_CODE(a6)
        bne.s   .abort
        tst.l   DEB_VEC(a6)
        beq.s   .abort
        lea     (msg_exc,pc),a0
        bsr     kputs
        move.l  DEB_VEC(a6),d0
        bsr     kputn
        lea     (msg_at,pc),a0
        bsr     kputs
        move.l  DEB_PC(a6),d0
        bsr     kputhex
        lea     (msg_task,pc),a0
        bsr     kputs
        move.l  DEB_TASK(a6),d0
        bsr     kputn
        bra.s   .held
.abort: lea     (msg_task,pc),a0
        bsr     kputs
        move.l  DEB_TASK(a6),d0
        bsr     kputn
        lea     (msg_abort1,pc),a0
        bsr     kputs
        move.l  DEB_CODE(a6),d0
        bsr     kputn
        lea     (msg_abort2,pc),a0
        bsr     kputs
        move.l  DEB_ARG(a6),d0
        bsr     kputhex
.held:  lea     (msg_held,pc),a0
        bra     kputs

; panic: a0 = a message; the kernel can't go on
panic:  bsr     ioff
        bsr     kputs
        ifd     LINUX
        moveq   #SYS_EXIT,d0
        moveq   #4,d1
        trap    #0
        else
.stop:  bra.s   .stop
        endif

; ---------------------------------------------------------------------
; The run-time library (as stage 1): store, globin, stop, level,
; longjump, muldiv, aptovec, bytes, coroutines, standalone console

; getvec_k: d1 = upper bound; d1 = vector (BCPL), or 0 with d0 = fault.
; Uses d0-d3, a0, a1. Interrupts must be off.
getvec_k:
        tst.l   d1
        bmi.s   .nostore
        addq.l  #1,d1
        or.l    #1,d1
        addq.l  #1,d1
        move.l  ROOTNODE+RTN_BLKLIST,d0
        lsl.l   #2,d0
        move.l  d0,a0
.next:  move.l  (a0),d0
        beq.s   .nostore
        bmi.s   .corrupt
        btst    #0,d0
        bne.s   .free
        lea     (a0,d0.l*4),a0
        bra.s   .next
.free:  move.l  a0,a1
.merge: subq.l  #1,d0
        lea     (a1,d0.l*4),a1
        move.l  (a1),d0
        beq.s   .merged
        bmi.s   .corrupt
        btst    #0,d0
        bne.s   .merge
.merged:
        move.l  a1,d2
        sub.l   a0,d2
        lsr.l   #2,d2
        move.l  d2,d3
        addq.l  #1,d3
        move.l  d3,(a0)
        cmp.l   d1,d2
        bhs.s   .fits
        move.l  a1,a0
        bra.s   .next
.fits:  move.l  d1,(a0)
        sub.l   d1,d2
        beq.s   .exact
        addq.l  #1,d2
        move.l  d2,(a0,d1.l*4)
.exact: lea     4(a0),a0
        move.l  a0,d1
        lsr.l   #2,d1
        rts
.nostore:
        moveq   #0,d1
        move.l  #E_NOSTORE,d0
        rts
.corrupt:
        move.l  #E_STORE,d1
        moveq   #0,d2
        bsr     abort_k
        bsr     ioff
        bra.s   .nostore

; getvec_z: getvec_k, and the vector zeroed (0..upb). Uses d0-d3, a0, a1.
getvec_z:
        move.l  d1,-(sp)
        bsr     getvec_k
        move.l  (sp)+,d0
        tst.l   d1
        beq.s   .done
        move.l  d1,d2
        lsl.l   #2,d2
        move.l  d2,a0
.clr:   clr.l   (a0)+
        dbra    d0,.clr
.done:  rts

; freevec_k: d1 = a vector, or 0. Uses d0, d1, a0.
freevec_k:
        tst.l   d1
        beq.s   .done
        lsl.l   #2,d1
        move.l  d1,a0
        move.l  -(a0),d0
        ble.s   .bad
        btst    #0,d0
        bne.s   .bad
        addq.l  #1,(a0)
.done:  rts
.bad:   lsr.l   #2,d1
        move.l  d1,d2
        move.l  #E_FREEVEC,d1
        bsr     abort_k
        bra     ioff                    ; (and return: nothing freed)

        cnop    0,4
        dc.b    7,"getvec "
getvec:
        bsr     ioff
        bsr     getvec_k
        tst.l   d1
        bne     kret
        move.l  d0,G_RESULT2*4(a5)
        bra     kret

        cnop    0,4
        dc.b    7,"freevec"
freevec:
        bsr     ioff
        bsr     freevec_k
        bra     kret

; globin_k: d1 = a segment (list of sections); d1 = -1, or 0 if a global
; was beyond globsize (the rest are still set). Uses d0-d3, a0, a1.
globin_k:
        moveq   #-1,d3
.seg:   tst.l   d1
        beq.s   .done
        lsl.l   #2,d1
        move.l  d1,a1
        move.l  (a1)+,d1
        move.l  (a1),d0
        lea     (a1,d0.l*4),a0
        subq.l  #4,a0
.entry: move.l  -(a0),d0
        beq.s   .seg
        move.l  -(a0),d2
        add.l   a1,d0
        cmp.l   (a5),d2
        bhi.s   .toobig
        move.l  d0,(a5,d2.l*4)
        bra.s   .entry
.toobig:
        moveq   #0,d3
        bra.s   .entry
.done:  move.l  d3,d1
        rts

        cnop    0,4
        dc.b    7,"globin "
globin:
        bsr     ioff
        bsr     globin_k
        tst.l   d1
        bne     kret
        move.l  #E_GLOBIN,d0
        bra     kerr

; stop(code): returncode := code; leave the coroutine, or end the task
        cnop    0,4
        dc.b    7,"stop   "
stop:
        move.l  d1,G_RETURNCODE*4(a5)
        move.l  G_STACKBASE*4(a5),d0
        lsl.l   #2,d0
        move.l  d0,a0
        tst.l   CO_CLLR(a0)
        bmi     task_end
        lea     COFRAME*4(a0),a4
        bra     co_fnret

        cnop    0,4
        dc.b    7,"level  "
level:
        move.l  a4,d1
        jmp     (a2)

        cnop    0,4
        dc.b    7,"longjum"
longjump:
        move.l  ARG2(a0),a1
        move.l  d1,a4
        jmp     (a1)

        cnop    0,4
        dc.b    7,"muldiv "
muldiv:
        muls.l  ARG2(a0),d0:d1
        divs.l  ARG3(a0),d0:d1
        move.l  d0,G_RESULT2*4(a5)
        jmp     (a2)

        cnop    0,4
        dc.b    7,"aptovec"
aptovec:
        move.l  a4,(a0)
        move.l  a2,4(a0)
        move.l  a1,8(a0)
        move.l  d1,12(a0)
        move.l  a0,a4
        lea     20(a4),a1
        move.l  a1,d1
        lsr.l   #2,d1
        move.l  16(a4),d0
        lea     4(a1,d0.l*4),a0
        move.l  d0,ARG2(a0)
        move.l  12(a4),a1
        lea     (bcplret,pc),a2
        jmp     (a1)

bcplret:
        move.l  4(a4),a0
        move.l  (a4),a4
        jmp     (a0)

        cnop    0,4
        dc.b    7,"byteget"
byteget:
        lsl.l   #2,d1
        add.l   ARG2(a0),d1
        move.l  d1,a1
        moveq   #0,d1
        move.b  (a1),d1
        jmp     (a2)

        cnop    0,4
        dc.b    7,"byteput"
byteput:
        lsl.l   #2,d1
        add.l   ARG2(a0),d1
        move.l  d1,a1
        move.b  ARG3+3(a0),(a1)
        jmp     (a2)

        cnop    0,4
        dc.b    7,"gbytes "
gbytes:
        move.l  d1,a1
        move.l  ARG2(a0),d0
        moveq   #0,d1
        cmp.l   #1,d0
        bne.s   .not1
        move.b  (a1),d1
        jmp     (a2)
.not1:  cmp.l   #2,d0
        bne.s   .not2
        move.w  (a1),d1
        jmp     (a2)
.not2:  move.l  (a1),d1
        jmp     (a2)

        cnop    0,4
        dc.b    7,"pbytes "
pbytes:
        move.l  d1,a1
        move.l  ARG2(a0),d0
        move.l  ARG3(a0),d1
        cmp.l   #1,d0
        bne.s   .not1
        move.b  d1,(a1)
        jmp     (a2)
.not1:  cmp.l   #2,d0
        bne.s   .not2
        move.w  d1,(a1)
        jmp     (a2)
.not2:  move.l  d1,(a1)
        jmp     (a2)

        cnop    0,4
        dc.b    7,"get2byt"
get2bytes:
        lsl.l   #2,d1
        move.l  d1,a1
        move.l  ARG2(a0),d0
        moveq   #0,d1
        move.w  (a1,d0.l*2),d1
        jmp     (a2)

        cnop    0,4
        dc.b    7,"put2byt"
put2bytes:
        lsl.l   #2,d1
        move.l  d1,a1
        move.l  ARG2(a0),d0
        move.w  ARG3+2(a0),(a1,d0.l*2)
        jmp     (a2)

        cnop    0,4
        dc.b    7,"sardch "
sardch:
        ifnd    LINUX
        move.w  sr,-(sp)
        endif
        bsr     ioff
        bsr     sys_getc
        ifd     LINUX
        tst.l   d0
        bmi     lx_saeof
        endif
        cmp.l   #13,d0
        bne.s   .notcr
        moveq   #10,d0
.notcr: move.l  d0,d1
        ifnd    LINUX
        move.w  (sp)+,sr
        endif
        jmp     (a2)

        cnop    0,4
        dc.b    7,"sawrch "
sawrch:
        ifnd    LINUX
        move.w  sr,-(sp)
        endif
        bsr     ioff
        move.l  d1,d0
        bsr     kputc
        ifnd    LINUX
        move.w  (sp)+,sr
        endif
        jmp     (a2)

; Coroutines (as stage 1)
co_loop:
        lea     16(a4),a0
        lea     (cowait,pc),a1
        lea     (co_gotarg,pc),a2
        jmp     (a1)
co_gotarg:
        lea     -COFRAME*4(a4),a1
        move.l  CO_FUNC(a1),a1
        lea     16(a4),a0
        lea     (co_fnret,pc),a2
        jmp     (a1)
co_fnret:
        bra     co_loop

        cnop    0,4
        dc.b    7,"createc"
createco:
        move.l  a4,(a0)
        move.l  a2,4(a0)
        move.l  a1,8(a0)
        move.l  d1,12(a0)
        move.l  a0,a4
        move.l  16(a4),d1
        bsr     ioff
        bsr     getvec_k
        bsr     ion
        tst.l   d1
        bne.s   .got
        move.l  d0,G_RESULT2*4(a5)
        bra     bcplret
.got:   move.l  d1,d2
        lsl.l   #2,d2
        move.l  d2,a1
        move.l  16(a4),d0
.zero:  clr.l   (a1)+
        dbra    d0,.zero
        move.l  d2,a1
        move.l  G_STACKBASE*4(a5),d0
        lsl.l   #2,d0
        move.l  d0,a0
        move.l  CO_LINK(a0),CO_LINK(a1)
        move.l  d1,CO_LINK(a0)
        move.l  G_STACKBASE*4(a5),CO_CLLR(a1)
        move.l  12(a4),CO_FUNC(a1)
        move.l  d1,d0
        add.l   16(a4),d0
        sub.l   #STACKMARGIN,d0
        move.l  d0,CO_SEND(a1)
        move.l  a4,CO_RESP(a0)
        move.l  d1,G_STACKBASE*4(a5)
        lea     COFRAME*4(a1),a4
        bra     co_loop

        cnop    0,4
        dc.b    7,"callco "
callco:
        move.l  a4,(a0)
        move.l  a2,4(a0)
        move.l  a1,8(a0)
        move.l  d1,12(a0)
        move.l  a0,a4
        move.l  d1,d0
        lsl.l   #2,d0
        move.l  d0,a1
        tst.l   CO_CLLR(a1)
        bne     coerr
        move.l  G_STACKBASE*4(a5),CO_CLLR(a1)
co_enter:
        move.l  G_STACKBASE*4(a5),d0
        lsl.l   #2,d0
        move.l  d0,a0
        move.l  a1,d0
        lsr.l   #2,d0
        move.l  d0,G_STACKBASE*4(a5)
        move.l  16(a4),d1
        move.l  a4,CO_RESP(a0)
        move.l  CO_RESP(a1),a4
        bra     bcplret

        cnop    0,4
        dc.b    7,"resumec"
resumeco:
        move.l  a4,(a0)
        move.l  a2,4(a0)
        move.l  a1,8(a0)
        move.l  d1,12(a0)
        move.l  a0,a4
        move.l  d1,d0
        lsl.l   #2,d0
        move.l  d0,a1
        move.l  G_STACKBASE*4(a5),d0
        cmp.l   d1,d0
        beq     co_enter
        lsl.l   #2,d0
        move.l  d0,a0
        tst.l   CO_CLLR(a1)
        bne     coerr
        move.l  CO_CLLR(a0),d0
        bmi     coerr
        move.l  d0,CO_CLLR(a1)
        clr.l   CO_CLLR(a0)
        bra     co_enter

        cnop    0,4
        dc.b    7,"cowait "
cowait:
        move.l  a4,(a0)
        move.l  a2,4(a0)
        move.l  a1,8(a0)
        move.l  d1,12(a0)
        move.l  a0,a4
        move.l  G_STACKBASE*4(a5),d0
        lsl.l   #2,d0
        move.l  d0,a0
        move.l  CO_CLLR(a0),d0
        ble     coerr
        move.l  d0,G_STACKBASE*4(a5)
        clr.l   CO_CLLR(a0)
        move.l  a4,CO_RESP(a0)
        lsl.l   #2,d0
        move.l  d0,a1
        move.l  CO_RESP(a1),a4
        bra     bcplret

        cnop    0,4
        dc.b    7,"deletec"
deleteco:
        move.l  d1,d0
        lsl.l   #2,d0
        move.l  d0,a1
        tst.l   CO_CLLR(a1)
        bne     coerr
        move.l  G_STACKBASE*4(a5),d0
.root:  lsl.l   #2,d0
        move.l  d0,a0
        move.l  CO_CLLR(a0),d0
        bgt.s   .root
.find:  move.l  CO_LINK(a0),d0
        beq     coerr
        cmp.l   d0,d1
        beq.s   .found
        lsl.l   #2,d0
        move.l  d0,a0
        bra.s   .find
.found: move.l  CO_LINK(a1),CO_LINK(a0)
        bsr     ioff
        bsr     freevec_k
        bra     kret

coerr:  move.l  #E_COROUTINE,d1
        moveq   #0,d2
        bsr     abort_k
        moveq   #0,d1
        bra     kret

; ---------------------------------------------------------------------
; Kernel output (polled, interrupts off)

kputc:  cmp.b   #10,d0
        bne     sys_putc
        moveq   #13,d0
        bsr     sys_putc
        moveq   #10,d0
        bra     sys_putc

kputs:  movem.l d1/a0,-(sp)
        moveq   #0,d1
        move.b  (a0)+,d1
        bra.s   .test
.loop:  moveq   #0,d0
        move.b  (a0)+,d0
        bsr     kputc
.test:  dbra    d1,.loop
        movem.l (sp)+,d1/a0
        rts

kputn:  movem.l d0-d2,-(sp)
        tst.l   d0
        bpl.s   .pos
        move.l  d0,-(sp)
        moveq   #'-',d0
        bsr     kputc
        move.l  (sp)+,d0
        neg.l   d0
.pos:   moveq   #0,d2
.div:   move.l  d0,d1
        divul.l #10,d1:d0
        add.b   #'0',d1
        move.l  d1,-(sp)
        addq.l  #1,d2
        tst.l   d0
        bne.s   .div
.out:   move.l  (sp)+,d0
        bsr     kputc
        subq.l  #1,d2
        bne.s   .out
        movem.l (sp)+,d0-d2
        rts

kputhex:
        movem.l d0-d2,-(sp)
        move.l  d0,d1
        moveq   #7,d2
.dig:   rol.l   #4,d1
        move.l  d1,d0
        and.l   #15,d0
        cmp.b   #10,d0
        blo.s   .num
        add.b   #'a'-'0'-10,d0
.num:   add.b   #'0',d0
        bsr     kputc
        dbra    d2,.dig
        movem.l (sp)+,d0-d2
        rts

; ---------------------------------------------------------------------
; The layer below

        ifd     LINUX

; sys_putc: d0 (a CR is dropped: Linux lines end with LF)
sys_putc:
        cmp.b   #13,d0
        beq.s   .cr
        movem.l d0-d3,-(sp)
        moveq   #SYS_WRITE,d0
        moveq   #1,d1
        move.l  sp,d2
        addq.l  #3,d2
        moveq   #1,d3
        trap    #0
        movem.l (sp)+,d0-d3
.cr:    rts

; lx_signals: breakpoints (trap #14: SIGILL) and exceptions (SIGILL,
; SIGTRAP, SIGBUS, SIGFPE, SIGSEGV) go to lx_signal, on a stack of its own
lx_signals:
        move.l  #2047,d1
        bsr     getvec_z
        lsl.l   #2,d1
        lea     (lx_sigstk,pc),a0
        move.l  d1,(a0)
        move.l  #SYS_SIGALTSTACK,d0
        move.l  a0,d1
        moveq   #0,d2
        trap    #0
        lea     (lx_sigact,pc),a0
        lea     (lx_signal,pc),a1
        move.l  a1,(a0)
        lea     (lx_signums,pc),a1
.next:  moveq   #0,d1
        move.b  (a1)+,d1
        beq.s   .done
        move.l  #SYS_RT_SIGACTION,d0
        move.l  a0,d2
        moveq   #0,d3
        moveq   #8,d4
        movem.l a0-a1,-(sp)
        trap    #0
        movem.l (sp)+,a0-a1
        bra.s   .next
.done:  rts

; lx_signal(sig, info, ucontext): as exc_common, with Linux's gregs
lx_signal:
        move.l  12(sp),a3
        lea     24(a3),a3               ; uc_mcontext.gregs
        lea     (deb_pkt,pc),a6
        move.l  a3,a0
        lea     DEB_D0(a6),a1
        moveq   #17,d0
.cp:    move.l  (a0)+,(a1)+
        dbra    d0,.cp
        bsr     crntcb
        move.l  TCB_TASKID(a0),DEB_TASK(a6)
        move.l  4(sp),d0
        move.l  d0,d1
        neg.l   d1
        move.l  d1,DEB_VEC(a6)
        cmp.l   #4,d0                   ; SIGILL: trap #14?
        bne.s   .exc
        move.l  DEB_PC(a6),a0
        cmp.w   #INSTR_BPT,-(a0)
        bne.s   .exc
        move.l  a0,DEB_PC(a6)
        move.l  #2,DEB_MODE(a6)
        move.l  (a0),DEB_CODE(a6)
        move.l  a0,d0
        lsr.l   #2,d0
        move.l  d0,DEB_ARG(a6)
        bra.s   .call
.exc:   move.l  #1,DEB_MODE(a6)
        move.l  #E_EXCEPTION,DEB_CODE(a6)
        move.l  DEB_PC(a6),DEB_ARG(a6)
.call:  move.l  a3,-(sp)
        bsr     deb_call
        bsr     deb_after
        move.l  (sp)+,a3
        lea     (deb_pkt,pc),a6
        move.l  a3,a0                   ; the registers back
        lea     DEB_D0(a6),a1
        moveq   #14,d1
.back:  move.l  (a1)+,(a0)+
        dbra    d1,.back
        move.l  DEB_PC(a6),64(a3)
        tst.l   DEB_TASK(a6)
        bne.s   .task
        lea     (msg_inkernel,pc),a0
        bra     panic
.task:  tst.l   d0
        beq.s   .ret
        move.l  60(a3),a0               ; held: it'll call deb_holdme
        move.l  64(a3),-(a0)
        move.l  a0,60(a3)
        lea     (deb_holdme,pc),a0
        move.l  a0,64(a3)
.ret:   rts

; The end of console input in sardch (standalone DEBUG) ends the run
lx_saeof:
        lea     (msg_eof,pc),a0
        bsr     kputs
        moveq   #SYS_EXIT,d0
        moveq   #0,d1
        trap    #0

; sys_getc: d0 = a character, -1 at the end of input (an LF is a CR, as
; from a terminal)
sys_getc:
        movem.l d1-d3,-(sp)
        clr.l   -(sp)
        moveq   #SYS_READ,d0
        moveq   #0,d1
        move.l  sp,d2
        addq.l  #3,d2
        moveq   #1,d3
        trap    #0
        move.l  d0,d1
        move.l  (sp)+,d0
        tst.l   d1
        bgt.s   .got
        moveq   #-1,d0
.got:   cmp.l   #10,d0
        bne.s   .done
        moveq   #13,d0
.done:  movem.l (sp)+,d1-d3
        rts

; lx_now: d0 = seconds since 1970; d1 = microseconds
lx_now:
        movem.l d2-d3,-(sp)
        subq.l  #8,sp
        moveq   #SYS_GETTIMEOFDAY,d0
        move.l  sp,d1
        moveq   #0,d2
        trap    #0
        move.l  (sp)+,d0
        move.l  (sp)+,d1
        movem.l (sp)+,d2-d3
        rts

; lx_poll: the idle task's work. The clock catches up with real time;
; the console devices are served: output at once, input when there is
; some (waiting up to a tick for it). At the end of input with nothing
; left to do, the run ends.
lx_poll:
        bsr     ioff
        ; output
.out:   lea     (dcb_conout,pc),a3
        move.l  DCB_WKQ(a3),d0
        beq.s   .outdone
        lsl.l   #2,d0
        move.l  d0,a1
        move.l  PKT_ARG1(a1),d0
        bsr     sys_putc
        bsr     dev_done
        bra.s   .out
.outdone:
        ; the clock: ticks since last time
        bsr     lx_now
        lea     (lx_lasttime,pc),a0
        sub.l   (a0),d0                 ; seconds
        mulu.l  #1000000,d0
        add.l   d1,d0
        sub.l   4(a0),d0                ; microseconds since then
        divul.l #20000,d0               ; ticks
        beq.s   .noticks
        move.l  d0,d4
        mulu.l  #20000,d0               ; move lasttime on that much
        add.l   4(a0),d0
.carry: cmp.l   #1000000,d0
        blo.s   .nocarry
        sub.l   #1000000,d0
        addq.l  #1,(a0)
        bra.s   .carry
.nocarry:
        move.l  d0,4(a0)
        subq.l  #1,d4
.tick:  bsr     clock_tick
        dbra    d4,.tick
.noticks:
        ; input, if a packet is waiting for it
        lea     (dcb_conin,pc),a3
        tst.l   DCB_WKQ(a3)
        beq.s   .noinput
        lea     (lx_eof,pc),a0
        tst.l   (a0)
        bne.s   .noinput
        bsr     lx_ready                ; within a tick?
        beq.s   .done
        bsr     sys_getc
        tst.l   d0
        bmi.s   .eof
        move.l  DCB_WKQ(a3),d1
        lsl.l   #2,d1
        move.l  d1,a1
        move.l  d0,PKT_RES1(a1)
        clr.l   PKT_RES2(a1)
        bsr     dev_done
        bra.s   .done
.eof:   lea     (lx_eof,pc),a0
        move.l  #1,(a0)
        bra.s   .done
.noinput:
        ; nothing to read: if input has ended, and no task is ready,
        ; nothing is waiting to be printed and nothing is waiting for
        ; the clock, it's all over; otherwise wait for a tick
        move.l  (swapto,pc),d0
        bne.s   .done
        lea     (lx_eof,pc),a0
        tst.l   (a0)
        beq.s   .sleep
        lea     (dcb_conout,pc),a0
        tst.l   DCB_WKQ(a0)
        bne.s   .done
        tst.l   ROOTNODE+RTN_CLWKQ
        bne.s   .sleep
        lea     (msg_eof,pc),a0
        bsr     kputs
        moveq   #SYS_EXIT,d0
        moveq   #0,d1
        trap    #0
.sleep: bsr     lx_wait
.done:  rts

; lx_ready: wait up to a tick for input; Z clear if there is some
lx_ready:
        movem.l d1-d3,-(sp)
        clr.l   -(sp)                   ; struct pollfd {0, POLLIN, 0}
        move.l  #$00010000,(sp)
        clr.l   -(sp)
        move.l  #SYS_POLL,d0
        move.l  sp,d1
        moveq   #1,d2
        moveq   #20,d3                  ; ms
        trap    #0
        addq.l  #8,sp
        movem.l (sp)+,d1-d3
        tst.l   d0
        bgt.s   .yes
        moveq   #0,d0
        rts
.yes:   moveq   #1,d0
        rts

; lx_wait: sleep a tick (poll with nothing to wait for)
lx_wait:
        movem.l d1-d3,-(sp)
        move.l  #SYS_POLL,d0
        moveq   #0,d1
        moveq   #0,d2
        moveq   #20,d3
        trap    #0
        movem.l (sp)+,d1-d3
        rts

; The console drivers under LINUX: the idle task does the work
lx_dinit:
        lea     (lx_start,pc),a0
        move.l  a0,DCB_START(a3)
        lea     (lx_stop,pc),a0
        move.l  a0,DCB_STOP(a3)
        rts
lx_start:
lx_stop:
lx_duninit:
        rts

        cnop    0,4
lx_driver:
        dc.l    0,0                     ; init, uninit (set at boot)

; The discs under LINUX: the files tripos.disc (unit 0) and fat.disc
; (unit 1), in the current directory
sys_discinit:
        movem.l d1-d3/a0,-(sp)
        clr.l   DCB_SIZE(a3)
        moveq   #SYS_OPEN,d0
        lea     (lx_discname,pc),a0
        tst.l   DCB_UNIT(a3)
        beq.s   .named
        lea     (lx_fatname,pc),a0
.named: move.l  a0,d1
        moveq   #2,d2                   ; O_RDWR
        moveq   #0,d3
        trap    #0
        tst.l   d0
        bmi.s   .none
        move.l  d0,DCB_FD(a3)
        move.l  d0,d1
        moveq   #SYS_LSEEK,d0
        moveq   #0,d2
        moveq   #2,d3                   ; SEEK_END
        trap    #0
        tst.l   d0
        bmi.s   .none
        moveq   #9,d1
        lsr.l   d1,d0                   ; blocks
        move.l  d0,DCB_SIZE(a3)
        clr.l   DCB_BASE(a3)
.none:  movem.l (sp)+,d1-d3/a0
        rts

; sys_discread/write: d1 = sector, a0 = buffer, a3 = the DCB; d0 = 0 if
; it worked
sys_discread:
        moveq   #SYS_READ,d0
        bra.s   lx_discio
sys_discwrite:
        moveq   #SYS_WRITE,d0
lx_discio:
        movem.l d1-d3/a0,-(sp)
        move.l  d0,-(sp)
        moveq   #9,d0                   ; seek to sector * 512
        move.l  d1,d2
        lsl.l   d0,d2
        moveq   #SYS_LSEEK,d0
        move.l  DCB_FD(a3),d1
        moveq   #0,d3
        trap    #0
        move.l  (sp)+,d0
        move.l  DCB_FD(a3),d1
        move.l  12(sp),d2               ; the buffer (saved a0)
        move.l  #512,d3
        trap    #0
        cmp.l   #512,d0
        bne.s   .bad
        moveq   #0,d0
        bra.s   .done
.bad:   moveq   #-1,d0
.done:  movem.l (sp)+,d1-d3/a0
        rts

lx_discname:    dc.b    "tripos.disc",0
lx_fatname:     dc.b    "fat.disc",0
        cnop    0,4
lx_lasttime:    dc.l    0,0
lx_eof:         dc.l    0

        else

; ---- Bare metal: the 68681 DUART (channel A) and the 68230 PI/T

; sys_putc: d0, polled
sys_putc:
        move.l  a0,-(sp)
        lea     DUART,a0
.wait:  btst    #2,DU_SRA(a0)           ; TxRDY
        beq.s   .wait
        move.b  d0,DU_TBA(a0)
        move.l  (sp)+,a0
        rts

; sys_getc: d0, polled
sys_getc:
        move.l  a0,-(sp)
        lea     DUART,a0
.wait:  btst    #0,DU_SRA(a0)           ; RxRDY
        beq.s   .wait
        moveq   #0,d0
        move.b  DU_RBA(a0),d0
        move.l  (sp)+,a0
        rts

; bare_vectors: every exception to exc_any, the DUART and PI/T to theirs
bare_vectors:
        sub.l   a0,a0
        lea     (exc_any,pc),a1
        move.w  #255,d3
.v:     move.l  a1,(a0)+
        dbra    d3,.v
        lea     (bpt_exc,pc),a1
        move.l  a1,VEC_BPT*4
        lea     (duart_int,pc),a1
        move.l  a1,VEC_DUART*4
        lea     (pit_int,pc),a1
        move.l  a1,VEC_PIT*4
        sub.l   a0,a0
        movec   a0,vbr
        rts

; bare_start: the clock (50 Hz) and the DUART's interrupt vector; the
; console's interrupts are turned on by its drivers as packets come
bare_start:
        lea     PIT,a0
        clr.b   PIT_TCR(a0)
        move.b  #VEC_PIT,PIT_TIVR(a0)
        clr.b   PIT_CPRH(a0)
        move.b  #PIT_COUNT>>8,PIT_CPRM(a0)
        move.b  #PIT_COUNT&255,PIT_CPRL(a0)
        move.b  #1,PIT_TSR(a0)
        move.b  #$a1,PIT_TCR(a0)        ; on, /32, interrupts
        lea     DUART,a0
        move.b  #VEC_DUART,DU_IVR(a0)
        lea     (du_imr,pc),a1
        clr.b   (a1)
        clr.b   DU_IMR(a0)
        rts

; du_imrset/clr: d0 = bits (the IMR can't be read, so it's shadowed)
du_imrset:
        lea     (du_imr,pc),a0
        or.b    d0,(a0)
        move.b  (a0),DUART+DU_IMR
        rts
du_imrclr:
        lea     (du_imr,pc),a0
        not.b   d0
        and.b   d0,(a0)
        move.b  (a0),DUART+DU_IMR
        rts

; Interrupts. The registers go on the interrupted task's machine stack,
; and the handler runs with all interrupts off (so handlers never nest,
; and the scheduler is never interrupted). If that made a more important
; task ready (swapto), and the interrupt came from task level, the
; interrupted task is saved as it is and the scheduler runs from swapto.
pit_int:
        movem.l d0-d7/a0-a6,-(sp)
        move.w  #$2700,sr               ; (no nesting: one handler at once)
        move.b  #1,PIT+PIT_TSR          ; acknowledge
        bsr     clock_tick
        bra     int_exit

duart_int:
        movem.l d0-d7/a0-a6,-(sp)
        move.w  #$2700,sr
        move.b  DUART+DU_ISR,d5
        and.b   (du_imr,pc),d5          ; the ones we asked for
        btst    #1,d5                   ; RxRDYA
        beq.s   .norx
        lea     (dcb_conin,pc),a3
        move.l  DCB_WKQ(a3),d0
        beq.s   .rxnone
        lsl.l   #2,d0
        move.l  d0,a1
        moveq   #0,d0
        move.b  DUART+DU_RBA,d0
        move.l  d0,PKT_RES1(a1)
        clr.l   PKT_RES2(a1)
        bsr     dev_done
        bne.s   .norx                   ; more packets: keep listening
.rxnone:
        moveq   #DU_RXRDYA,d0
        bsr     du_imrclr
.norx:  btst    #0,d5                   ; TxRDYA: the character went
        beq     int_exit
        lea     (dcb_conout,pc),a3
        tst.l   DCB_WKQ(a3)
        beq.s   .txnone
        bsr     dev_done
        beq.s   .txnone
        move.l  PKT_ARG1(a1),d0         ; the next one
        move.b  d0,DUART+DU_TBA
        bra     int_exit
.txnone:
        moveq   #DU_TXRDYA,d0
        bsr     du_imrclr

int_exit:
        move.l  (swapto,pc),d0
        beq.s   .back
        move.w  60(sp),d1               ; the interrupted SR
        and.w   #$0700,d1
        bne.s   .back                   ; from an interrupt or the kernel
        move.l  d0,a3
        bsr     crntcb
        cmp.l   a0,a3
        beq.s   .back
        or.l    #S_INT,TCB_STATE(a0)
        move.l  sp,TCB_MSP(a0)
        bra     sched
.back:  lea     (swapto,pc),a0
        clr.l   (a0)
        movem.l (sp)+,d0-d7/a0-a6
        rte

; Exceptions: a breakpoint (trap #14), or any other, which goes to
; DEBUG as an abort (code 99, arg the PC) and can't go on. The registers
; go to deb_pkt (and back, as DEBUG may change them); the task is held,
; or goes on. An exception in the kernel stops it, after DEBUG.
bpt_exc:
        movem.l d0-d7/a0-a6,-(sp)
        move.w  #$2700,sr
        subq.l  #2,62(sp)               ; back to the trap
        moveq   #2,d5
        bra.s   exc_common
exc_any:
        movem.l d0-d7/a0-a6,-(sp)
        move.w  #$2700,sr
        moveq   #1,d5
exc_common:
        lea     (deb_pkt,pc),a6
        move.l  sp,a0
        lea     DEB_D0(a6),a1
        moveq   #14,d0
.cp:    move.l  (a0)+,(a1)+
        dbra    d0,.cp
        moveq   #0,d0
        move.w  66(sp),d0               ; format/vector word
        move.l  d0,d1
        and.w   #$0fff,d1
        lsr.w   #2,d1
        move.l  d1,DEB_VEC(a6)
        lsr.w   #8,d0
        lsr.w   #4,d0
        lea     (exc_sizes,pc),a0
        moveq   #0,d1
        move.b  (a0,d0.w),d1
        add.l   sp,d1
        add.l   #60,d1
        move.l  d1,DEB_A7(a6)           ; sp before the exception
        move.l  62(sp),DEB_PC(a6)
        moveq   #0,d0
        move.w  60(sp),d0
        move.l  d0,DEB_SR(a6)
        move.l  d5,DEB_MODE(a6)
        bsr     crntcb
        move.l  TCB_TASKID(a0),d0
        cmp.l   #2,d5
        beq.s   .bpt
        move.w  60(sp),d1
        and.w   #$0700,d1
        beq.s   .intask
        moveq   #0,d0                   ; the kernel, or an interrupt
.intask:
        move.l  d0,DEB_TASK(a6)
        move.l  #E_EXCEPTION,DEB_CODE(a6)
        move.l  DEB_PC(a6),DEB_ARG(a6)
        bra.s   .call
.bpt:   move.l  d0,DEB_TASK(a6)
        move.l  DEB_PC(a6),a0
        move.l  (a0),DEB_CODE(a6)
        move.l  a0,d0
        lsr.l   #2,d0
        move.l  d0,DEB_ARG(a6)
.call:  bsr     deb_call
        bsr     deb_after
        lea     (deb_pkt,pc),a6
        move.l  sp,a0                   ; the registers back
        lea     DEB_D0(a6),a1
        moveq   #14,d1
.back:  move.l  (a1)+,(a0)+
        dbra    d1,.back
        move.l  DEB_PC(a6),62(sp)
        tst.l   DEB_TASK(a6)
        bne.s   .task
        lea     (msg_inkernel,pc),a0
        bra     panic
.task:  tst.l   d0
        bne.s   .hold
        movem.l (sp)+,d0-d7/a0-a6
        rte
.hold:  bsr     crntcb
        or.l    #S_HOLD+S_INT,TCB_STATE(a0)
        move.l  sp,TCB_MSP(a0)
        bra     sched_top

; The 68030's exception frame sizes, by format
exc_sizes:
        dc.b    8,8,12,12,16,8,8,60,58,20,32,92,24,8,8,8

; The console drivers. Input (-3): a packet turns the receiver interrupt
; on; each character finishes the head packet. Output (-4): a packet's
; character is sent when it reaches the head of the queue, and the
; packet finishes when the DUART can take the next.
du_ininit:
        lea     (du_in_start,pc),a0
        move.l  a0,DCB_START(a3)
        lea     (du_in_stop,pc),a0
        move.l  a0,DCB_STOP(a3)
        rts
du_in_start:
        moveq   #DU_RXRDYA,d0
        bra     du_imrset
du_in_stop:
        rts

du_outinit:
        lea     (du_out_start,pc),a0
        move.l  a0,DCB_START(a3)
        lea     (du_out_stop,pc),a0
        move.l  a0,DCB_STOP(a3)
        rts
du_out_start:                           ; a1 = the packet
        move.l  PKT_ARG1(a1),d0
.wait:  btst    #2,DUART+DU_SRA         ; (TxRDY: usually at once)
        beq.s   .wait
        move.b  d0,DUART+DU_TBA
        moveq   #DU_TXRDYA,d0
        bra     du_imrset
du_out_stop:
        rts
du_uninit:
        rts

; The discs on the board: the CompactFlash card, polled, 16-bit
; transfers. Unit 0 is the first MBR partition of type $7F (TRIPOS),
; unit 1 the first FAT one.
sys_discinit:
        movem.l d1-d4/a0-a1,-(sp)
        clr.l   DCB_SIZE(a3)
        lea     CF,a1
        bsr     cf_wait
        bne     .none
        move.b  #$e0,CF_LBA3(a1)        ; the master, LBA
        move.b  #$81,CF_FEATURE(a1)     ; 16-bit transfers
        move.b  #CF_SETFEATURES,CF_COMMAND(a1)
        bsr     cf_wait
        moveq   #0,d1                   ; the MBR
        lea     (cf_sector,pc),a0
        bsr     sys_discread
        tst.l   d0
        bne.s   .none
        lea     (cf_sector,pc),a0
        cmp.w   #$55aa,510(a0)
        bne.s   .none
        lea     446(a0),a0
        moveq   #3,d4
.part:  move.b  4(a0),d0
        tst.l   DCB_UNIT(a3)
        bne.s   .fat
        cmp.b   #PART_TRIPOS,d0
        beq.s   .found
        bra.s   .nextp
.fat:   lea     (fat_types,pc),a1
.ftype: tst.b   (a1)
        beq.s   .nextp
        cmp.b   (a1)+,d0
        bne.s   .ftype
        bra.s   .found
.nextp: lea     16(a0),a0
        dbra    d4,.part
        bra.s   .none
.found: lea     8(a0),a0                ; little-endian start and size
        bsr.s   .le32
        move.l  d0,DCB_BASE(a3)
        bsr.s   .le32
        move.l  d0,DCB_SIZE(a3)
.none:  movem.l (sp)+,d1-d4/a0-a1
        rts
.le32:  moveq   #3,d1
        moveq   #0,d0
        addq.l  #4,a0
.byte:  lsl.l   #8,d0
        move.b  -(a0),d0
        dbra    d1,.byte
        addq.l  #4,a0
        rts

fat_types:
        dc.b    $01,$04,$06,$0b,$0c,$0e,0   ; FAT12, FAT16 (CHS and LBA), FAT32
        cnop    0,4

; cf_wait: wait for the card not to be busy; Z clear if it never was
cf_wait:
        move.l  #CF_TIMEOUT,d0
.loop:  btst    #CF_BSY,CF+CF_STATUS
        beq.s   .ready
        subq.l  #1,d0
        bne.s   .loop
        moveq   #1,d0                   ; (Z clear)
        rts
.ready: moveq   #0,d0
        rts

; cf_drq: wait for data (DRQ), or an error; Z clear on an error
cf_drq:
        move.l  #CF_TIMEOUT,d0
.loop:  move.b  CF+CF_STATUS,d2
        btst    #CF_ERR,d2
        bne.s   .err
        btst    #CF_BSY,d2
        bne.s   .not
        btst    #CF_DRQ,d2
        bne.s   .ready
.not:   subq.l  #1,d0
        bne.s   .loop
.err:   moveq   #1,d0
        rts
.ready: moveq   #0,d0
        rts

; cf_lba: the command block for sector d1, one sector
cf_lba: lea     CF,a1
        move.b  d1,CF_LBA0(a1)
        move.l  d1,d2
        lsr.l   #8,d2
        move.b  d2,CF_LBA1(a1)
        lsr.l   #8,d2
        move.b  d2,CF_LBA2(a1)
        lsr.l   #8,d2
        and.b   #$0f,d2
        or.b    #$e0,d2
        move.b  d2,CF_LBA3(a1)
        move.b  #1,CF_COUNT(a1)
        rts

; sys_discread/write: d1 = sector, a0 = buffer; d0 = 0 if it worked.
; Uses d0-d2, a1.
sys_discread:
        move.l  a0,-(sp)
        bsr     cf_wait
        bne.s   .bad
        bsr     cf_lba
        move.b  #CF_READ,CF_COMMAND(a1)
        tst.b   CF_STATUS(a1)           ; (BSY takes 400 ns to show)
        tst.b   CF_STATUS(a1)
        bsr     cf_wait
        bne.s   .bad
        bsr     cf_drq
        bne.s   .bad
        move.w  #255,d0
.word:  move.w  CF+CF_DATA,(a0)+
        dbra    d0,.word
        moveq   #0,d0
        move.l  (sp)+,a0
        rts
.bad:   moveq   #-1,d0
        move.l  (sp)+,a0
        rts

sys_discwrite:
        move.l  a0,-(sp)
        bsr     cf_wait
        bne.s   .bad
        bsr     cf_lba
        move.b  #CF_WRITE,CF_COMMAND(a1)
        tst.b   CF_STATUS(a1)
        tst.b   CF_STATUS(a1)
        bsr     cf_wait
        bne.s   .bad
        bsr     cf_drq
        bne.s   .bad
        move.w  #255,d0
.word:  move.w  (a0)+,CF+CF_DATA
        dbra    d0,.word
        tst.b   CF+CF_STATUS
        tst.b   CF+CF_STATUS
        bsr     cf_wait
        bne.s   .bad
        move.b  CF+CF_STATUS,d0
        and.b   #(1<<CF_ERR)+(1<<CF_DWF),d0
        bne.s   .bad
        moveq   #0,d0
        move.l  (sp)+,a0
        rts
.bad:   moveq   #-1,d0
        move.l  (sp)+,a0
        rts

        cnop    0,4
cf_sector:
        rept    128
        dc.l    0
        endr

        cnop    0,4
du_indriver:    dc.l    0,0
du_outdriver:   dc.l    0,0
du_imr:         dc.l    0

        endif

; ---------------------------------------------------------------------
; Data

        cnop    0,4
idletcb:
        dc.l    0                       ; link: the end of the chain
        dc.l    0                       ; id
        dc.l    0                       ; priority
        dc.l    0                       ; work queue
        dc.l    0                       ; state: always ready
        rept    TCB_UPB-4
        dc.l    0
        endr

ipkt:   dc.l    0,0,0,0,0,0,0,0,0,0,0       ; (queued: link 0)
swapto: dc.l    0                       ; a TCB that should run now
bioserr:        dc.l    0
deb_sstk:       dc.l    0               ; standalone DEBUG's stack (BCPL)
        cnop    0,4
deb_pkt:
        rept    DEB_LONGS
        dc.l    0
        endr
        ifd     LINUX
lx_sigstk:      dc.l    0,0,8188        ; stack_t: sp, flags, size
lx_sigact:      dc.l    0,$08000004,0,0,0 ; handler, SA_ONSTACK|SA_SIGINFO
lx_signums:     dc.b    4,5,7,8,11,0
        cnop    0,4
        endif
bios_bank0:     dc.l    0,0
bios_bank1:     dc.l    0,0             ; size 0: no bank 1
objtab: rept    32
        dc.l    0
        endr
segtab: rept    32
        dc.l    0
        endr

        cnop    0,4
systype:        dc.b    4,"SBC3"
        cnop    0,4
msg_nostore:    dc.b    25,"TRIPOS: not enough store",10
msg_activate:   dc.b    25,"TRIPOS: can't start task "
msg_task:       dc.b    13,"TRIPOS: task "
msg_abort1:     dc.b    13,": abort code "
msg_abort2:     dc.b    6,", arg "
msg_held:       dc.b    8," (held)",10
msg_exc:        dc.b    18,"TRIPOS: exception "
msg_at:         dc.b    4," at "
msg_inkernel:   dc.b    15," in the kernel",10
msg_eof:        dc.b    24,10,"(end of console input)",10

; ---------------------------------------------------------------------
; Configuration: segments and tasks (made by the build)

        cnop    0,4
        include "config.i"

; ---------------------------------------------------------------------
; The kernel's global table

        cnop    0,4
        dc.l    0
        dc.l    G_STOP,stop-KHS
        dc.l    G_GBYTES,gbytes-KHS
        dc.l    G_PBYTES,pbytes-KHS
        dc.l    G_BYTEGET,byteget-KHS
        dc.l    G_BYTEPUT,byteput-KHS
        dc.l    G_LEVEL,level-KHS
        dc.l    G_LONGJUMP,longjump-KHS
        dc.l    G_MULDIV,muldiv-KHS
        dc.l    G_APTOVEC,aptovec-KHS
        dc.l    G_SARDCH,sardch-KHS
        dc.l    G_SAWRCH,sawrch-KHS
        dc.l    G_CREATECO,createco-KHS
        dc.l    G_DELETECO,deleteco-KHS
        dc.l    G_CALLCO,callco-KHS
        dc.l    G_COWAIT,cowait-KHS
        dc.l    G_RESUMECO,resumeco-KHS
        dc.l    G_GLOBIN,globin-KHS
        dc.l    G_GETVEC,getvec-KHS
        dc.l    G_FREEVEC,freevec-KHS
        dc.l    G_CREATEDEV,createdev-KHS
        dc.l    G_DELETEDEV,deletedev-KHS
        dc.l    G_CREATETASK,createtask-KHS
        dc.l    G_DELETETASK,deletetask-KHS
        dc.l    G_CHANGEPRI,changepri-KHS
        dc.l    G_SETFLAGS,setflags-KHS
        dc.l    G_TESTFLAGS,testflags-KHS
        dc.l    G_ABORT,abort-KHS
        dc.l    G_HOLD,hold-KHS
        dc.l    G_RELEASE,release-KHS
        dc.l    G_TASKWAIT,taskwait-KHS
        dc.l    G_QPKT,qpkt-KHS
        dc.l    G_DQPKT,dqpkt-KHS
        dc.l    G_GET2BYTES,get2bytes-KHS
        dc.l    G_PUT2BYTES,put2bytes-KHS
        dc.l    G_PUT2BYTES
KHE:
        dc.l    T_END
