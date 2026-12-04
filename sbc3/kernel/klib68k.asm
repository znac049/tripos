; TRIPOS kernel and run-time library for the 68030 (SBC3): stage 1.
;
; Stage 1 runs one BCPL program as the only task, with no scheduler,
; packets or devices: enough to run BLIB and the generated code. It
; provides the machine-code globals of TRIPOS's klib and mlib that don't
; need tasks: getvec, freevec, globin, stop, abort, level, longjump,
; muldiv, aptovec, the coroutines, byte and half-word access (byteget,
; byteput, gbytes, pbytes, get2bytes, put2bytes), and the
; standalone console (sardch, sawrch). The specification is the PDP-11
; klib and mlib (pdp11/sys/asm in the TRIPOS archive).
;
; The image this file starts is:
;   entry   bra.w boot
;   the kernel, laid out as a TRIPOS section (T.HUNK, size, section
;           name, code, global table), so globin treats it like any other
;   TRIPOS object files (from sial-68k's TRIPOS switch), one after another
;   dc.l 0
; It is position independent and runs where it is loaded. At boot, the
; hunk headers are made into a TRIPOS segment list in place (each hunk's
; size word, before its word 0, becomes the link), and globin fills in
; the global vector from all of them. Then START (global 1) is called
; with argument 0, and its result (or stop's code) ends the run.
;
; BCPL conventions (sial-68k): A d1, B d2, C d3, P a4, G a5, P and G as
; byte addresses. A call has a0 = the new P, a1 = the entry, a2 = the
; return address, d1 = the first argument; the caller stores the other
; arguments at NP!4 (16(a0)) onwards. A BCPL function stores P (a4), a2,
; a1 and d1 at NP!0..3 and sets P := NP; it returns by
;   move.l 4(a4),a0; move.l (a4),a4; jmp (a0)
; with the result in d1. Compiled code uses only d0-d4, a0-a2, a4 and a5,
; and keeps nothing in the registers across a call but P and G. The
; machine stack (sp) belongs to the kernel: BCPL never touches it, so a
; coroutine switch only has to change P.
;
; Routines here that don't call BCPL are "leaves": they build no frame
; and return with jmp (a2), leaving a4 and a5 alone. Those that switch
; coroutines or call BCPL build a frame like a BCPL function.
;
; The layer underneath (console, memory, exit) is chosen when assembling:
;   MEGADOS  a program run by Mega-DOS's load and go (BIOS calls, trap #0)
;   LINUX    a Linux m68k program, for testing under qemu-m68k
; (and later BARE, with its own DUART driver, started by a loader program
; as emutos and netbsd are).

        machine 68030
        section .text,code

; Sizes
GLOBSIZE        equ     1000            ; global vector upper bound
ROOTSTACK       equ     4000            ; root coroutine stack, words
POOLSIZE        equ     1048576         ; the store getvec manages, bytes
STACKMARGIN     equ     50              ; co.send is this far from the end

; Globals (word numbers, from LIBHDR)
G_GLOBSIZE      equ     0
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
G_ABORT         equ     38
G_CURRENTDIR    equ     51
G_CIS           equ     52
G_COS           equ     53
G_GET2BYTES     equ     94
G_PUT2BYTES     equ     95
G_CONSOLETASK   equ     105

; Coroutine stack base (LIBHDR CO.*), byte offsets. The first frame on a
; coroutine stack is at word COFRAME.
CO_LINK         equ     0*4
CO_CLLR         equ     1*4             ; caller; 0 inactive, -1 root
CO_SEND         equ     2*4             ; stack end (BCPL pointer)
CO_RESP         equ     3*4             ; P (byte address) when suspended
CO_FUNC         equ     4*4
COFRAME         equ     6

; TRIPOS object file items, and fault codes (PDP-11 klib/mlib)
T_HUNK          equ     1000
T_END           equ     1002
SECWORD         equ     12345
E_NOSTORE       equ     103             ; getvec: not enough store
E_GLOBIN        equ     111             ; globin: global beyond globsize
E_COROUTINE     equ     195             ; bad coroutine call
E_STORE         equ     197             ; free store chain corrupt
E_FREEVEC       equ     199             ; freevec of a bad block
E_UNSETGLOBAL   equ     100             ; (exit status) unset global called

; A leaf's arguments: the first is in d1, the rest at NP!4 onwards
ARG2            equ     16
ARG3            equ     20


; ---------------------------------------------------------------------
; The image starts here: the first instruction is the entry point.

entry:
        bra.w   boot

        cnop    0,4
khunk:  dc.l    T_HUNK,(KHE-KHS)/4
KHS:    dc.l    (KHE-KHS)/4             ; word 0: the section's size
        dc.l    SECWORD
        dc.b    17,"KLIB68K stage 1  ",0,0

; Each routine is preceded by its name, as TRIPOS's 68000 code generator
; did it (for DEBUG): 7 characters, as a BCPL string.

; ---------------------------------------------------------------------
; Boot

        cnop    0,4
        dc.b    7,"boot   "
boot:
        ; The store: a block from the layer below, made into one free
        ; block followed by the zero word that ends the chain
        move.l  #POOLSIZE,d0
        bsr     sys_alloc
        tst.l   d0
        bne.s   .gotstore
        lea     (msg_nostore,pc),a0
        bsr     kputs
        moveq   #1,d0
        bra     sys_exit
.gotstore:
        addq.l  #3,d0                   ; long word aligned
        and.b   #$fc,d0
        lea     (blklist,pc),a0
        move.l  d0,(a0)
        move.l  d0,a0
        move.l  #POOLSIZE/4-4,d1        ; words in the block (even)
        addq.l  #1,d1                   ; free
        move.l  d1,(a0)
        add.l   #(POOLSIZE/4-4)*4,a0
        clr.l   (a0)                    ; end of chain

        ; The global vector: G!0 is its size, and every other global
        ; points into a table that reports a call of an unset global
        move.l  #GLOBSIZE,d1
        bsr     getvec_k
        tst.l   d1
        beq     nostore
        lsl.l   #2,d1
        move.l  d1,a5                   ; G
        move.l  #GLOBSIZE,(a5)
        lea     (unsettab+4,pc),a0      ; (global 0 has no entry used)
        move.l  #GLOBSIZE-1,d0
        lea     4(a5),a1
.fillg: move.l  a0,(a1)+
        addq.l  #4,a0
        dbra    d0,.fillg

        ; Make the hunks a segment list, in place: the size word before
        ; each hunk's word 0 becomes its link (word 0 still has the size)
        lea     (khunk,pc),a0           ; the first T.HUNK
        lea     (seglist,pc),a1         ; where to put the next link
.hunk:  move.l  (a0),d0
        cmp.l   #T_HUNK,d0
        beq.s   .ahunk
        cmp.l   #T_END,d0
        bne.s   .nothunk
        addq.l  #4,a0                   ; the end of an object file
        bra.s   .hunk
.nothunk:
        tst.l   d0
        beq.s   .hunksdone              ; the end of the image
        lea     (msg_badimage,pc),a0
        bsr     kputs
        moveq   #2,d0
        bra     sys_exit
.ahunk: move.l  4(a0),d0                ; the hunk's size in words
        lea     4(a0),a2                ; its link word
        move.l  a2,d1
        lsr.l   #2,d1
        move.l  d1,(a1)                 ; the last link points here
        clr.l   (a2)
        move.l  a2,a1
        lea     8(a0,d0.l*4),a0         ; the next item
        bra.s   .hunk
.hunksdone:
        move.l  (seglist,pc),d1
        bsr     globin_k
        tst.l   d1
        bne.s   .globinok
        lea     (msg_globin,pc),a0
        bsr     kputs
        moveq   #3,d0
        bra     sys_exit
.globinok:

        ; Data globals
        clr.l   G_RESULT2*4(a5)
        clr.l   G_RETURNCODE*4(a5)
        clr.l   G_TCB*4(a5)
        move.l  #1,G_TASKID*4(a5)
        clr.l   G_CURRENTDIR*4(a5)
        clr.l   G_CIS*4(a5)
        clr.l   G_COS*4(a5)
        clr.l   G_CONSOLETASK*4(a5)

        ; The root coroutine's stack
        move.l  #ROOTSTACK,d1
        bsr     getvec_k
        tst.l   d1
        beq     nostore
        move.l  d1,G_STACKBASE*4(a5)
        move.l  d1,d2
        lsl.l   #2,d2
        move.l  d2,a0
        clr.l   CO_LINK(a0)
        move.l  #-1,CO_CLLR(a0)         ; the root
        move.l  d1,d0
        add.l   #ROOTSTACK-STACKMARGIN,d0
        move.l  d0,CO_SEND(a0)
        clr.l   CO_RESP(a0)
        clr.l   CO_FUNC(a0)

        ; START(0), on the root stack
        lea     COFRAME*4(a0),a0        ; its frame
        sub.l   a4,a4
        moveq   #0,d1
        move.l  G_START*4(a5),a1
        lea     (rootret,pc),a2
        jmp     (a1)

; START has returned, or stop was called on the root stack: d1 is the
; result, which is the program's exit status
rootret:
        move.l  d1,d0
        bra     sys_exit

nostore:
        lea     (msg_nostore,pc),a0
        bsr     kputs
        moveq   #1,d0
        bra     sys_exit

; ---------------------------------------------------------------------
; The store. Blocks follow one another from blklist to a zero word. Each
; starts with its size in words (even, counting this word); the low bit
; is set if the block is free. A vector is the block after its first
; word, so v!-1 is the size. (As the PDP-11 klib.)

; getvec_k: d1 = upper bound; returns d1 = the vector (BCPL pointer), or
; 0 with d0 = the fault. Keeps a4, a5 and everything but d0-d3, a0, a1.
getvec_k:
        tst.l   d1
        bmi.s   .nostore
        addq.l  #1,d1                   ; words in the vector
        or.l    #1,d1                   ; made odd
        addq.l  #1,d1                   ; with the size word: even
        move.l  (blklist,pc),a0
.next:  move.l  (a0),d0
        beq.s   .nostore                ; end of the chain
        bmi.s   .corrupt
        btst    #0,d0
        bne.s   .free
        lea     (a0,d0.l*4),a0          ; allocated: skip it
        bra.s   .next
.free:  ; a free block at a0: merge the free blocks that follow it
        move.l  a0,a1
.merge: subq.l  #1,d0                   ; size without the free bit
        lea     (a1,d0.l*4),a1
        move.l  (a1),d0
        beq.s   .merged
        bmi.s   .corrupt
        btst    #0,d0
        bne.s   .merge
.merged:
        move.l  a1,d2
        sub.l   a0,d2
        lsr.l   #2,d2                   ; words from a0 to a1
        move.l  d2,d3
        addq.l  #1,d3
        move.l  d3,(a0)                 ; one free block
        cmp.l   d1,d2
        bhs.s   .fits
        move.l  a1,a0                   ; too small: on from its end
        bra.s   .next
.fits:  move.l  d1,(a0)                 ; allocated, d1 words
        sub.l   d1,d2
        beq.s   .exact
        addq.l  #1,d2                   ; the rest, free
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
        bra     abort_k

; freevec_k: d1 = a vector from getvec, or 0. Keeps all but d0, d1, a0.
freevec_k:
        tst.l   d1
        beq.s   .done
        lsl.l   #2,d1
        move.l  d1,a0
        move.l  -(a0),d0
        ble.s   .bad                    ; negative or zero: not a block
        btst    #0,d0
        bne.s   .bad                    ; already free
        addq.l  #1,(a0)
.done:  rts
.bad:   lsr.l   #2,d1
        move.l  d1,d2
        move.l  #E_FREEVEC,d1
        bra     abort_k

        cnop    0,4
        dc.b    7,"getvec "
getvec:
        bsr     getvec_k
        tst.l   d1
        bne.s   .ok
        move.l  d0,G_RESULT2*4(a5)
.ok:    jmp     (a2)

        cnop    0,4
        dc.b    7,"freevec"
freevec:
        move.l  a2,-(sp)
        bsr     freevec_k
        move.l  (sp)+,a2
        jmp     (a2)

; ---------------------------------------------------------------------
; globin(seglist): fills in the globals from each section's table (at
; its end: 0, g1, offset1, ..., gk, offsetk, maxg; read backwards). A
; global gets the section's byte address (word 0) + offset. Returns
; seglist, or 0 (with result2 = 111) if a global is beyond globsize; the
; others are still set.

; globin_k: d1 = seglist; returns d1 = seglist, or 0. Uses d0-d3, a0, a1.
globin_k:
        move.l  d1,d3                   ; the result
.seg:   tst.l   d1
        beq.s   .done
        lsl.l   #2,d1
        move.l  d1,a1                   ; the link word
        move.l  (a1)+,d1                ; the next section; a1 = word 0
        move.l  (a1),d0                 ; the size in words
        lea     (a1,d0.l*4),a0          ; the end
        subq.l  #4,a0                   ; skip maxg
.entry: move.l  -(a0),d0                ; offset
        beq.s   .seg                    ; the 0 at the table's start
        move.l  -(a0),d2                ; g
        add.l   a1,d0                   ; the value
        cmp.l   (a5),d2                 ; beyond globsize? (unsigned)
        bhi.s   .toobig
        move.l  d0,(a5,d2.l*4)
        bra.s   .entry
.toobig:
        moveq   #0,d3                   ; fail, but set the rest
        bra.s   .entry
.done:  move.l  d3,d1
        rts

        cnop    0,4
        dc.b    7,"globin "
globin:
        move.l  a2,-(sp)
        bsr     globin_k
        move.l  (sp)+,a2
        tst.l   d1
        bne.s   .ok
        move.l  #E_GLOBIN,G_RESULT2*4(a5)
.ok:    jmp     (a2)

; ---------------------------------------------------------------------
; stop(code): sets returncode and leaves the current coroutine, as if its
; function had returned code; on the root stack, ends the program.

        cnop    0,4
        dc.b    7,"stop   "
stop:
        move.l  d1,G_RETURNCODE*4(a5)
        move.l  G_STACKBASE*4(a5),d0
        lsl.l   #2,d0
        move.l  d0,a0
        tst.l   CO_CLLR(a0)
        bmi     rootret                 ; the root: d1 is the status
        lea     COFRAME*4(a0),a4        ; the coroutine's loop frame
        bra     co_fnret

; abort(code, arg): no DEBUG yet, so report and end the program
        cnop    0,4
        dc.b    7,"abort  "
abort:
        move.l  ARG2(a0),d2
abort_k:                                ; d1 = code, d2 = arg
        move.l  d2,-(sp)
        move.l  d1,-(sp)
        lea     (msg_abort1,pc),a0
        bsr     kputs
        move.l  (sp),d0
        bsr     kputn
        lea     (msg_abort2,pc),a0
        bsr     kputs
        move.l  4(sp),d0
        bsr     kputn
        moveq   #10,d0
        bsr     kputc
        move.l  (sp)+,d0
        addq.l  #4,sp
        bra     sys_exit

; ---------------------------------------------------------------------
; level() = the caller's P; longjump(p, label) resumes at label with P = p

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

; muldiv(a, b, c) = a*b/c, with the remainder in result2 (a*b as 64 bits)
        cnop    0,4
        dc.b    7,"muldiv "
muldiv:
        muls.l  ARG2(a0),d0:d1          ; d0:d1 = a*b
        divs.l  ARG3(a0),d0:d1          ; d1 = quotient, d0 = remainder
        move.l  d0,G_RESULT2*4(a5)
        jmp     (a2)

; aptovec(f, upb) = f(v, upb), v being a vector of upb+1 words in
; aptovec's own stack frame
        cnop    0,4
        dc.b    7,"aptovec"
aptovec:
        move.l  a4,(a0)                 ; a BCPL frame
        move.l  a2,4(a0)
        move.l  a1,8(a0)
        move.l  d1,12(a0)
        move.l  a0,a4
        lea     20(a4),a1               ; v: after P!0..P!4
        move.l  a1,d1
        lsr.l   #2,d1                   ; (BCPL pointer)
        move.l  16(a4),d0               ; upb
        lea     4(a1,d0.l*4),a0         ; f's frame, after v!upb
        move.l  d0,ARG2(a0)
        move.l  12(a4),a1               ; f
        lea     (bcplret,pc),a2
        jmp     (a1)

; Return from a routine with a BCPL frame (result in d1)
bcplret:
        move.l  4(a4),a0
        move.l  (a4),a4
        jmp     (a0)

; ---------------------------------------------------------------------
; Bytes and half words. gbytes and pbytes take a byte address and a size
; of 1, 2 or 4 (68000 TRIPOS only); get2bytes and put2bytes a BCPL
; pointer and a half-word offset.

        cnop    0,4
        dc.b    7,"byteget"
byteget:                                ; byteget(v, i) = v%i
        lsl.l   #2,d1
        add.l   ARG2(a0),d1
        move.l  d1,a1
        moveq   #0,d1
        move.b  (a1),d1
        jmp     (a2)

        cnop    0,4
        dc.b    7,"byteput"
byteput:                                ; byteput(v, i, ch)
        lsl.l   #2,d1
        add.l   ARG2(a0),d1
        move.l  d1,a1
        move.b  ARG3+3(a0),(a1)
        jmp     (a2)

        cnop    0,4
        dc.b    7,"gbytes "
gbytes:                                 ; gbytes(byteaddr, size)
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
pbytes:                                 ; pbytes(byteaddr, size, val)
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
get2bytes:                              ; get2bytes(v, i)
        lsl.l   #2,d1
        move.l  d1,a1
        move.l  ARG2(a0),d0
        moveq   #0,d1
        move.w  (a1,d0.l*2),d1
        jmp     (a2)

        cnop    0,4
        dc.b    7,"put2byt"
put2bytes:                              ; put2bytes(v, i, w)
        lsl.l   #2,d1
        move.l  d1,a1
        move.l  ARG2(a0),d0
        move.w  ARG3+2(a0),(a1,d0.l*2)
        jmp     (a2)

; ---------------------------------------------------------------------
; The standalone console

        cnop    0,4
        dc.b    7,"sardch "
sardch:
        move.l  a2,-(sp)
        bsr     sys_getc                ; d0 = the character, or -1
        move.l  (sp)+,a2
        cmp.l   #13,d0
        bne.s   .notcr
        moveq   #10,d0                  ; Return is a newline
.notcr: move.l  d0,d1
        jmp     (a2)

        cnop    0,4
        dc.b    7,"sawrch "
sawrch:
        move.l  a2,-(sp)
        move.l  d1,d0
        bsr     kputc
        move.l  (sp)+,a2
        jmp     (a2)

; ---------------------------------------------------------------------
; Coroutines (as the PDP-11 mlib). STACKBASE is the current coroutine's
; stack base. A suspended coroutine's CO_RESP is the P of the call that
; suspended it (to callco, resumeco or cowait), so resuming it is a
; return from that call: P := CO_RESP, then bcplret, with d1 the value.

; The loop every coroutine runs, on a frame at COFRAME in its stack:
;   r := cowait(r); r := fn(r); and again
co_loop:                                ; d1 = r, a4 = the loop frame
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

; createco(fn, size) = a new coroutine, or 0
        cnop    0,4
        dc.b    7,"createc"
createco:
        move.l  a4,(a0)
        move.l  a2,4(a0)
        move.l  a1,8(a0)
        move.l  d1,12(a0)
        move.l  a0,a4
        move.l  16(a4),d1               ; size
        bsr     getvec_k
        tst.l   d1
        bne.s   .got
        move.l  d0,G_RESULT2*4(a5)
        bra     bcplret                 ; 0: no store
.got:   move.l  d1,d2                   ; the new stack base, v
        lsl.l   #2,d2
        move.l  d2,a1
        move.l  16(a4),d0               ; zero it
.zero:  clr.l   (a1)+
        dbra    d0,.zero
        move.l  d2,a1                   ; v (byte address)
        move.l  G_STACKBASE*4(a5),d0    ; the current coroutine
        lsl.l   #2,d0
        move.l  d0,a0
        move.l  CO_LINK(a0),CO_LINK(a1) ; linked in after it
        move.l  d1,CO_LINK(a0)
        move.l  G_STACKBASE*4(a5),CO_CLLR(a1) ; called by it, for now
        move.l  12(a4),CO_FUNC(a1)      ; fn
        move.l  d1,d0
        add.l   16(a4),d0
        sub.l   #STACKMARGIN,d0
        move.l  d0,CO_SEND(a1)
        move.l  a4,CO_RESP(a0)          ; the creator, suspended here
        move.l  d1,G_STACKBASE*4(a5)
        lea     COFRAME*4(a1),a4        ; onto the new stack, where the
        bra     co_loop                 ; cowait(v) returns v to the creator

; callco(cptr, arg): activate cptr, called by the current coroutine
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
        move.l  d0,a1                   ; new
        tst.l   CO_CLLR(a1)
        bne     coerr                   ; already active
        move.l  G_STACKBASE*4(a5),CO_CLLR(a1)
co_enter:                               ; a1 = new (byte address)
        move.l  G_STACKBASE*4(a5),d0    ; old
        lsl.l   #2,d0
        move.l  d0,a0
        move.l  a1,d0
        lsr.l   #2,d0
        move.l  d0,G_STACKBASE*4(a5)
        move.l  16(a4),d1               ; arg
        move.l  a4,CO_RESP(a0)          ; old suspended here
        move.l  CO_RESP(a1),a4
        bra     bcplret

; resumeco(cptr, arg): the current coroutine gives way to cptr, which
; takes over its caller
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
        move.l  d0,a1                   ; new
        move.l  G_STACKBASE*4(a5),d0
        cmp.l   d1,d0
        beq     co_enter                ; itself
        lsl.l   #2,d0
        move.l  d0,a0                   ; old
        tst.l   CO_CLLR(a1)
        bne     coerr                   ; new already active
        move.l  CO_CLLR(a0),d0
        bmi     coerr                   ; old is the root
        move.l  d0,CO_CLLR(a1)
        clr.l   CO_CLLR(a0)
        bra     co_enter

; cowait(arg): back to the coroutine that called this one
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
        move.l  d0,a0                   ; old
        move.l  CO_CLLR(a0),d0          ; its caller
        ble     coerr                   ; the root, or not active
        move.l  d0,G_STACKBASE*4(a5)
        clr.l   CO_CLLR(a0)
        move.l  a4,CO_RESP(a0)
        lsl.l   #2,d0
        move.l  d0,a1
        move.l  CO_RESP(a1),a4
        bra     bcplret                 ; d1 is still arg

; deleteco(cptr): free an inactive coroutine
        cnop    0,4
        dc.b    7,"deletec"
deleteco:
        move.l  d1,d0
        lsl.l   #2,d0
        move.l  d0,a1                   ; cptr
        tst.l   CO_CLLR(a1)
        bne     coerr                   ; active
        move.l  G_STACKBASE*4(a5),d0    ; down to the root
.root:  lsl.l   #2,d0
        move.l  d0,a0
        move.l  CO_CLLR(a0),d0
        bgt.s   .root
.find:  move.l  CO_LINK(a0),d0          ; along the chain from there
        beq     coerr                   ; not there
        cmp.l   d0,d1
        beq.s   .found
        lsl.l   #2,d0
        move.l  d0,a0
        bra.s   .find
.found: move.l  CO_LINK(a1),CO_LINK(a0) ; unlinked
        move.l  a2,-(sp)
        bsr     freevec_k
        move.l  (sp)+,a2
        jmp     (a2)

coerr:  move.l  #E_COROUTINE,d1
        moveq   #0,d2
        bra     abort_k

; ---------------------------------------------------------------------
; Calls of unset globals: global n holds unsettab + 4n, a bsr.w to
; unsetg, which works n out from its return address.

unsetg: move.l  (sp)+,d0
        lea     (unsettab+4,pc),a0
        sub.l   a0,d0
        lsr.l   #2,d0                   ; n
        move.l  d0,-(sp)
        lea     (msg_unset1,pc),a0
        bsr     kputs
        move.l  (sp)+,d0
        bsr     kputn
        lea     (msg_unset2,pc),a0
        bsr     kputs
        move.l  a2,d0
        bsr     kputhex
        moveq   #10,d0
        bsr     kputc
        moveq   #E_UNSETGLOBAL,d0
        bra     sys_exit

        cnop    0,4
unsettab:
        rept    GLOBSIZE+1
        bsr.w   unsetg
        endr
unsettabend:

; ---------------------------------------------------------------------
; Kernel output, through the layer below

; kputc: d0 = a character; a newline is CR LF on the console
kputc:  cmp.b   #10,d0
        bne     sys_putc
        moveq   #13,d0
        bsr     sys_putc
        moveq   #10,d0
        bra     sys_putc

; kputs: a0 = a BCPL string (byte address)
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

; kputn: d0 in decimal
kputn:  movem.l d0-d2,-(sp)
        tst.l   d0
        bpl.s   .pos
        move.l  d0,-(sp)
        moveq   #'-',d0
        bsr     kputc
        move.l  (sp)+,d0
        neg.l   d0
.pos:   moveq   #0,d2                   ; digits pushed
.div:   move.l  d0,d1
        divul.l #10,d1:d0               ; d0 = d0/10, d1 = remainder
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

; kputhex: d0 in 8 hex digits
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
; The layer below: sys_putc (d0), sys_getc (-> d0, -1 at end of input),
; sys_alloc (d0 bytes -> d0 address, or 0), sys_exit (d0 status; doesn't
; return). Each keeps every register but d0.

        ifd     LINUX

; Linux system calls: d0 = number, d1... = arguments, trap #0
sys_putc:
        movem.l d1-d3,-(sp)
        move.l  d0,-(sp)
        moveq   #4,d0                   ; write(1, &c, 1)
        moveq   #1,d1
        move.l  sp,d2
        addq.l  #3,d2
        moveq   #1,d3
        trap    #0
        addq.l  #4,sp
        movem.l (sp)+,d1-d3
        rts

sys_getc:
        movem.l d1-d3,-(sp)
        clr.l   -(sp)
        moveq   #3,d0                   ; read(0, &c, 1)
        moveq   #0,d1
        move.l  sp,d2
        addq.l  #3,d2
        moveq   #1,d3
        trap    #0
        tst.l   d0
        bgt.s   .got
        moveq   #-1,d0
        addq.l  #4,sp
        bra.s   .done
.got:   move.l  (sp)+,d0
.done:  movem.l (sp)+,d1-d3
        rts

sys_alloc:
        movem.l d1-d6,-(sp)
        move.l  d0,d2                   ; mmap2(0, size, RW, PRIVATE|ANON, -1, 0)
        move.l  #192,d0
        moveq   #0,d1
        moveq   #3,d3
        moveq   #$22,d4
        moveq   #-1,d5
        moveq   #0,d6
        trap    #0
        cmp.l   #-4096,d0
        bls.s   .ok
        moveq   #0,d0                   ; an error
.ok:    movem.l (sp)+,d1-d6
        rts

sys_exit:
        move.l  d0,d1
        moveq   #1,d0                   ; exit(status)
        trap    #0

        else

; Mega-DOS BIOS calls: push &err, three arguments and the number, then
; call a trap #0; rts (the handler wants that return address)
BIOS_PUTCHAR    equ     0
BIOS_GETCHAR    equ     1
BIOS_EXIT       equ     3
BIOS_MALLOC     equ     13
PROGRAM_PID     equ     2

bios:   ; d0 = number, d1-d3 = arguments
        pea     (bioserr,pc)
        move.l  d3,-(sp)
        move.l  d2,-(sp)
        move.l  d1,-(sp)
        move.l  d0,-(sp)
        bsr.s   .trap
        lea     20(sp),sp
        rts
.trap:  trap    #0
        rts

sys_putc:
        movem.l d1-d3,-(sp)
        move.l  d0,d2
        moveq   #0,d1                   ; port 0, the console
        moveq   #BIOS_PUTCHAR,d0
        bsr     bios
        movem.l (sp)+,d1-d3
        rts

; A terminal sends CR (or CR LF) for Return, and sardch makes CR the
; newline, so an LF is dropped: one left over from Mega-DOS's command line
; would otherwise look like an empty line.
sys_getc:
        movem.l d1-d3,-(sp)
.again: moveq   #0,d1
        moveq   #BIOS_GETCHAR,d0
        bsr     bios
        cmp.l   #10,d0
        beq.s   .again
        movem.l (sp)+,d1-d3
        rts

sys_alloc:
        movem.l d1-d3,-(sp)
        move.l  d0,d1
        moveq   #PROGRAM_PID,d2
        moveq   #BIOS_MALLOC,d0
        bsr     bios
        movem.l (sp)+,d1-d3
        rts

sys_exit:
        move.l  d0,d1
        moveq   #PROGRAM_PID,d2
        moveq   #BIOS_EXIT,d0
        bsr     bios
        bra     sys_exit                ; (doesn't return)

        endif

; ---------------------------------------------------------------------
; Messages (BCPL strings)

msg_nostore:    dc.b    25,"TRIPOS: not enough store",10
msg_badimage:   dc.b    38,"TRIPOS: bad image (not a TRIPOS hunk)",10
msg_globin:     dc.b    45,"TRIPOS: a global is beyond the global vector",10
msg_abort1:     dc.b    20,"TRIPOS: abort, code "
msg_abort2:     dc.b    6,", arg "
msg_unset1:     dc.b    29,"TRIPOS: call of unset global "
msg_unset2:     dc.b    7,", from "

; Variables
        cnop    0,4
blklist:        dc.l    0               ; the store chain (byte address)
seglist:        dc.l    0               ; the image's hunks
bioserr:        dc.l    0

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
        dc.l    G_ABORT,abort-KHS
        dc.l    G_GET2BYTES,get2bytes-KHS
        dc.l    G_PUT2BYTES,put2bytes-KHS
        dc.l    G_PUT2BYTES             ; the highest global referenced
KHE:
        dc.l    T_END
