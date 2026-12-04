// GETHEX -- reconstructed for the SBC3 port (original "bcpl.gethex" is not
// in the TRIPOS archive).  From its callers:
//   gethex(string, v, words)  parses STRING as hex into the WORDS-word
//   vector V (most significant word first, right-justified); TRUE iff every
//   character is a hex digit and the value fits.
LET GETHEX(STRING, V, WORDS) = VALOF
$( LET DIGITS = WORDS * BYTESPERWORD * 2
   LET LEN = STRING%0
   IF LEN = 0 | LEN > DIGITS RESULTIS FALSE
   FOR I = 0 TO WORDS-1 DO V!I := 0
   FOR I = 1 TO LEN DO
   $( LET C = CAPITALCH(STRING%I)
      LET D = '0' <= C <= '9' -> C - '0',
              'A' <= C <= 'F' -> C - 'A' + 10, -1
      LET POS = LEN - I                    // hex digit position from right
      LET W = WORDS - 1 - POS / (BYTESPERWORD*2)
      IF D < 0 RESULTIS FALSE
      V!W := V!W | (D << (4 * (POS REM (BYTESPERWORD*2))))
   $)
   RESULTIS TRUE
$)
