// ASSIGNLIB -- reconstructed for the SBC3 port (original "bcpl.assignlib"
// is not in the TRIPOS archive).  Modelled on make.task.assignment in
// sys/bcpl/cli-init.  Assignment nodes (IOHDR ASS.*) hang off
// rootnode!rtn.info!info.assignments; NAME has no trailing colon.

LET MAKE.ASSIGNMENT(NAME, TASK, LOCK) BE
$( LET LV.ALIST = ROOTNODE!RTN.INFO + INFO.ASSIGNMENTS
   LET AVEC = GETVEC(ASS.NAME + NAME%0/BYTESPERWORD)
   IF AVEC=0 THEN ABORT(RESULT2)
   AVEC!ASS.LINK := !LV.ALIST
   AVEC!ASS.TASK := TASK
   AVEC!ASS.DIR  := LOCK
   AVEC!ASS.TYPE := DT.DISC
   AVEC!ASS.DEV  := 0
   FOR I = 0 TO NAME%0 DO (AVEC+ASS.NAME)%I := NAME%I
   !LV.ALIST := AVEC
$)

AND MAKE.TASK.ASSIGNMENT(NAME, TASK) BE MAKE.ASSIGNMENT(NAME, TASK, 0)

// Unlink and free the assignment called NAME (case-insensitive).
// Its directory lock, if any, is freed.  Result TRUE if one was found.
AND DELETE.ASSIGNMENT(NAME) = VALOF
$( LET LV.A = ROOTNODE!RTN.INFO + INFO.ASSIGNMENTS
   UNTIL !LV.A = 0 DO
   $( LET A = !LV.A
      IF COMPSTRING(A+ASS.NAME, NAME) = 0 DO
      $( !LV.A := A!ASS.LINK
         UNLESS A!ASS.DIR = 0 DO FREEOBJ(A!ASS.DIR)
         FREEVEC(A)
         RESULTIS TRUE
      $)
      LV.A := A + ASS.LINK
   $)
   RESULTIS FALSE
$)
