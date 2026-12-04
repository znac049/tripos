// OBJINFO -- reconstructed interface for the SBC3 port (original
// "bcpl.objinfo" is not in the TRIPOS archive).
// The manifests and global numbers are copied from the private copy in
// com/bcpl/ex.  The library hid the layout of the ACTION.EXAMINEOBJECT reply,
// which belongs to the disc file handler (FH3) -- also missing from the
// archive.  These functions are PLACEHOLDERS that always fail with
// result2 = 851 (error.NotAvailable) until the SBC3 file handler defines the
// examine layout; then they should be rewritten to decode it.
//
//   objinfo.ex  (code, lock, infovec, result)    field from an examine reply
//   objinfo.lock(code, lock, infovec)            fill infovec for a lock
//   objinfo.obj (code, name, result, a, b)       field for a named object
// codes: objinfo.key/size/access/type/date/infov.  result: a word pointer.
MANIFEST $(
   OBJINFO.KEY    = 1     // puid or some unique identifying key
   OBJINFO.SIZE   = 2     // size in device dependent units
   OBJINFO.ACCESS = 3     // access permitted to object
   OBJINFO.TYPE   = 4     // type of object
   OBJINFO.DATE   = 6     // creation or last update date
   OBJINFO.INFOV  = 7     // fill in information vector
$)

LET OBJINFO.EX(CODE, LOCK, INFOV, RESULT) = VALOF
$( RESULT2 := 851; RESULTIS FALSE $)

AND OBJINFO.LOCK(CODE, LOCK, INFOV) = VALOF
$( RESULT2 := 851; RESULTIS FALSE $)

AND OBJINFO.OBJ(CODE, NAME, RESULT, A, B) = VALOF
$( RESULT2 := 851; RESULTIS FALSE $)
