// PRELOADHDR -- reconstructed for the SBC3 port (original "bcpl.preloadhdr"
// is not in the TRIPOS archive).
// Packet types understood by the PRELOAD: handler (sys/bcpl/preload-handler)
// and sent by seglib (loadseg/unloadseg) and c/preload.  The original
// values are unknown; these only need to agree among those three modules,
// and are chosen well clear of the file-handler ACTION.* codes (0..37).
MANIFEST $(
   ACT.LOAD      = 3001   // preload a file:        arg1 = name
   ACT.UNLOAD    = 3002   // drop a preloaded file:  arg1 = name
   ACT.LOADSEG   = 3003   // loadseg via the cache:  arg1, arg2 unused; arg3 = dir lock, arg4 = name
   ACT.UNLOADSEG = 3004   // unloadseg via cache:    arg3 = segment
   ACT.LIST      = 3005   // res1 = count, res2 = list of LE.* nodes (caller frees)
   ACT.MONITOR   = 3006

   // Load-list entry returned by ACT.LIST
   LE.LINK       = 0
   LE.NAME       = 1      // getvec'd string copy
   LE.ADDRESS    = 2      // segment address, 0 if not loaded
   LE.LENGTH     = 3      // segment length
   LE.SIZE       = 3      // upper bound for getvec
$)
