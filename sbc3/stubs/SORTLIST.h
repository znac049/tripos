// SORTLIST -- reconstructed for the SBC3 port (original "bcpl.sortlist" is
// not in the TRIPOS archive).  From its callers (c/sort, c/spell):
//   sortlist(lvhead, 0, 0, link, compare)
// sorts the chain at !lvhead in place, LINK being the word offset of the
// link field and COMPARE(a, b) returning <0, 0, >0 like compstring.  Both
// callers pass 0 for the second and third arguments; their original meaning
// is unknown and they are ignored here.  Stable merge sort.
LET SORTLIST(LVHEAD, A, B, LINK, COMPARE) BE
$( LET LIST = !LVHEAD
   LET INSIZE, MERGES = 1, 0
   IF LIST = 0 RETURN
   $( LET P = LIST
      LET TAIL = 0
      MERGES := 0
      LIST := 0
      UNTIL P = 0 DO
      $( LET Q = P
         LET PSIZE, QSIZE = 0, INSIZE
         MERGES := MERGES + 1
         FOR I = 1 TO INSIZE DO
         $( PSIZE := PSIZE + 1
            Q := Q!LINK
            IF Q = 0 BREAK
         $)
         UNTIL PSIZE = 0 & (QSIZE = 0 | Q = 0) DO
         $( LET E = ?
            TEST PSIZE = 0 THEN
            $( E := Q; Q := Q!LINK; QSIZE := QSIZE - 1 $)
            ELSE TEST QSIZE = 0 | Q = 0 THEN
            $( E := P; P := P!LINK; PSIZE := PSIZE - 1 $)
            ELSE TEST COMPARE(P, Q) <= 0 THEN
            $( E := P; P := P!LINK; PSIZE := PSIZE - 1 $)
            ELSE
            $( E := Q; Q := Q!LINK; QSIZE := QSIZE - 1 $)
            TEST TAIL = 0 THEN LIST := E ELSE TAIL!LINK := E
            TAIL := E
         $)
         P := Q
      $)
      TAIL!LINK := 0
      INSIZE := INSIZE * 2
   $) REPEATUNTIL MERGES <= 1
   !LVHEAD := LIST
$)
