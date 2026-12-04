
// ---- Added for the SBC3 port (appended to LIBHDR by build.sh) ----
// g/libhdr (the 68000 libhdr) leaves these two out; the values are the
// 68000 ones from lsi4-root/g/std-libhdr, the authoritative multi-machine
// LIBHDR, which otherwise agrees with g/libhdr on every shared name.
// TCB.UPB will need revisiting if the SBC3 klib changes the TCB tail.
MANIFEST $( TCB.UPB = 40; LOWBYTELS = FALSE $)

// Old name for splitname, still used by sys/bcpl/find.
GLOBAL $( SPLIT : 107 $)
