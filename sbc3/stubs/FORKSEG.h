// FORKSEG -- reconstructed interface for the SBC3 port (original
// "bcpl.forkseg" is not in the TRIPOS archive).  From c/alarm and c/diary:
//   task := forkseg(segname, a, b, c, arg1, arg2)
// loads SEGNAME and starts it as a new task, returning its task number or
// 0.  The meaning of A, B, C (stack size / priority / ...) is not recorded.
// PLACEHOLDER: always fails (result 0, result2 = 851) until the SBC3 klib
// fixes createtask's arguments.
LET FORKSEG(NAME, A, B, C, ARG1, ARG2) = VALOF
$( RESULT2 := 851; RESULTIS 0 $)
