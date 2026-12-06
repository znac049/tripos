// OBJINFO for the SBC3 port (the original "bcpl.objinfo" is not in the
// TRIPOS archive). The manifests and global numbers are those of the
// private copy in com/bcpl/ex; the functions decode the reply to
// ACTION.EXAMINEOBJECT (or ACTION.EXAMINENEXT) from the SBC3's handlers,
// which is FH3's info vector (FH3MANIFESTS INFO.*): both the TRIPOS disc's
// (sbc3-fh) and FAT0:'s (sbc3-fat) give it.
//
//   objinfo.lock(code, lock, infov)              examine lock into infov
//                                                (code objinfo.infov)
//   objinfo.ex  (code, lock, infov, result)      a field of the reply in
//                                                infov, into result
//   objinfo.obj (code, name, result, a, b)       a field for a named object
//                                                (infov: result is the
//                                                vector to fill)
//
// The fields, as com/bcpl/ex, copydir and tls use them:
//   objinfo.key     result!0 the object's key (result!1 0)
//   objinfo.size    result!0, result!1: the size in bytes, high and low
//                   word (on a 32-bit machine, 0 and the size)
//   objinfo.access  result!0: access bits (filehdr's access.r, .w, .d):
//                   a disc has no protection, so all of them
//   objinfo.type    !result: 1 a directory (or the root), 2 a file
//                   (filehdr's type.dir and type.file)
//   objinfo.date    result!0..2: the date stamp (days, minutes, ticks)
// Anything else fails with result2 = 851 (error.NotAvailable).
//
// The handlers write no more of the info vector than its first 37 words
// (com/bcpl/ex gives it 55).

MANIFEST $(
   OBJINFO.KEY    = 1     // puid or some unique identifying key
   OBJINFO.SIZE   = 2     // size in device dependent units
   OBJINFO.ACCESS = 3     // access permitted to object
   OBJINFO.TYPE   = 4     // type of object
   OBJINFO.DATE   = 6     // creation or last update date
   OBJINFO.INFOV  = 7     // fill in information vector
$)

LET OBJINFO.LOCK(CODE, LOCK, INFOV) = VALOF
$( LET TASK = LOCK = 0 -> TASK.FILEHANDLER, LOCK!3      // LOCK.TASK
   UNLESS CODE = OBJINFO.INFOV DO $( RESULT2 := 851; RESULTIS FALSE $)
   RESULTIS SENDPKT(NOTINUSE, TASK, 23, 0, 0, LOCK, INFOV)  // EXAMINEOBJECT
$)

AND OBJINFO.EX(CODE, LOCK, INFOV, RESULT) = VALOF
$( LET DTYPE = INFOV!1                                  // INFO.DTYPE
   SWITCHON CODE INTO
   $( CASE OBJINFO.KEY:
         RESULT!0, RESULT!1 := INFOV!0, 0               // INFO.KEY
         RESULTIS TRUE
      CASE OBJINFO.SIZE:
         RESULT!0 := 0
         RESULT!1 := DTYPE = -3 -> INFOV!31, 0          // ST.FILE, INFO.SIZE
         RESULTIS TRUE
      CASE OBJINFO.ACCESS:
         RESULT!0 := #X0007                             // ACCESS.R|W|D
         RESULTIS TRUE
      CASE OBJINFO.TYPE:
         !RESULT := DTYPE = -3 -> 2, 1                  // TYPE.FILE, TYPE.DIR
         RESULTIS TRUE
      CASE OBJINFO.DATE:
         FOR I = 0 TO 2 DO RESULT!I := INFOV!(33+I)     // INFO.DATE
         RESULTIS TRUE
      DEFAULT:
         RESULT2 := 851
         RESULTIS FALSE
   $)
$)

AND OBJINFO.OBJ(CODE, NAME, RESULT, A, B) = VALOF
$( LET LOCK = LOCATEOBJ(NAME)
   LET INFOV = VEC 64                                   // INFO.UPB
   LET OK = ?
   IF LOCK = 0 RESULTIS FALSE
   TEST CODE = OBJINFO.INFOV
   THEN OK := OBJINFO.LOCK(CODE, LOCK, RESULT)
   ELSE OK := OBJINFO.LOCK(OBJINFO.INFOV, LOCK, INFOV) &
            OBJINFO.EX(CODE, LOCK, INFOV, RESULT)
   $( LET R2 = RESULT2
      FREEOBJ(LOCK)
      RESULT2 := R2
   $)
   RESULTIS OK
$)
