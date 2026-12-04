#!/usr/bin/env python3
"""TRIPOS disc images for the SBC3.

The format is TRIPOS's FH3 disc structure as AmigaDOS inherited it (the
Amiga "old filing system", OFS): 512-byte blocks of 128 big-endian long
words. The archive keeps FH3's block-head layout (fh3manifests: type,
own key, high sequence, data size, first/next key, checksum, data from
word 6) but not where it put the fields at the end of a block, which
FH3 worked out at run time; those follow AmigaDOS.

  block 0, 1     reserved (block 0 has AmigaDOS's "DOS\0" and the root
                 key, so Amiga tools can check an image)
  root           at nblocks // 2: type 2, hash table, bitmap pointers,
                 dates, disc name; secondary type 1
  directory      type 2, hash table, name, parent; secondary type 2
  file header    type 2, data block keys (in reverse order from word
                 77), size in bytes; secondary type -3; extension blocks
                 (type 16) when there are more than 72 data blocks
  data block     type 8, header key, sequence (from 1), bytes used (up to
                 488), next data block; the data from word 6
  bitmap         word 0 checksum, then a bit per block from block 2 on
                 (set: free)

Every block except a bitmap block has a checksum in word 5 that makes
its words add up to 0. Names are BCPL strings of up to 30 characters;
the hash of a name is the AmigaDOS (non-international) one.

  tripdisc.py create IMAGE BLOCKS [NAME]      an empty disc
  tripdisc.py mkdir IMAGE PATH                a directory
  tripdisc.py put IMAGE HOSTFILE PATH         a file (PATH: dirs by '.')
  tripdisc.py list IMAGE                      everything, recursively
  tripdisc.py get IMAGE PATH HOSTFILE         a file out again
  tripdisc.py check IMAGE                     structure and checksums

Paths use '.' between directories, as TRIPOS does ("C.ECHO").
"""
import struct, sys, time

BS = 128                    # long words per block
BB = BS * 4                 # bytes per block
HT = BS - 56                # hash table size (72)
DATA = (BS - 6) * 4         # data bytes per data block (488)
T_SHORT, T_DATA, T_LIST = 2, 8, 16
ST_ROOT, ST_USERDIR, ST_FILE = 1, 2, -3

# word offsets (as AmigaDOS)
HASHTAB = 6
BM_FLAG, BM_PAGES = BS - 50, BS - 49        # root
PROTECT, BYTESIZE, COMMENT = BS - 48, BS - 47, BS - 46
DAYS, MINS, TICKS = BS - 23, BS - 22, BS - 21
NAME = BS - 20
V_DAYS, C_DAYS = BS - 10, BS - 7            # root: volume, creation dates
HASHCHAIN, PARENT, EXTENSION, STYPE = BS - 4, BS - 3, BS - 2, BS - 1

def s32(x):
    x &= 0xFFFFFFFF
    return x - (1 << 32) if x & 0x80000000 else x

def tripos_now():
    t = int(time.time()) - 252460800        # since 1 Jan 1978
    return t // 86400, (t % 86400) // 60, (t % 60) * 50

def hashname(name):
    h = len(name)
    for c in name.upper():
        h = (h * 13 + ord(c)) & 0x7FF
    return h % HT

class Disc:
    def __init__(self, path):
        self.path = path
        self.data = bytearray(open(path, 'rb').read())
        self.n = len(self.data) // BB
        self.root = self.n // 2

    def save(self):
        open(self.path, 'wb').write(self.data)

    # blocks as lists of signed longs
    def rd(self, k):
        return list(struct.unpack('>%di' % BS, self.data[k*BB:(k+1)*BB]))
    def wr(self, k, b, csum=True):
        if csum:
            b[5] = 0
            b[5] = s32(-sum(b))
        self.data[k*BB:(k+1)*BB] = struct.pack('>%di' % BS, *[s32(x) for x in b])

    @staticmethod
    def setname(b, off, name, maxlen):
        raw = name.encode('latin-1')[:maxlen]
        bs = bytes([len(raw)]) + raw
        bs += b'\0' * (((maxlen + 1 + 3) // 4) * 4 - len(bs))
        for i in range(len(bs) // 4):
            b[off + i] = s32(struct.unpack('>I', bs[4*i:4*i+4])[0])
    @staticmethod
    def getname(b, off):
        raw = b''.join(struct.pack('>i', x) for x in b[off:off+8])
        return raw[1:1+raw[0]].decode('latin-1')

    # the bitmap (in the root's first bitmap pages)
    def bitmap_keys(self):
        r = self.rd(self.root)
        return [k for k in r[BM_PAGES:BM_PAGES+25] if k]
    def isfree(self, k):
        i = k - 2; per = (BS - 1) * 32
        bm = self.rd(self.bitmap_keys()[i // per])
        w = 1 + (i % per) // 32; bit = (i % per) % 32
        return (bm[w] >> bit) & 1
    def setfree(self, k, free):
        i = k - 2; per = (BS - 1) * 32
        key = self.bitmap_keys()[i // per]
        bm = self.rd(key)
        w = 1 + (i % per) // 32; bit = (i % per) % 32
        v = bm[w] & 0xFFFFFFFF
        v = v | (1 << bit) if free else v & ~(1 << bit)
        bm[w] = s32(v)
        bm[0] = 0; bm[0] = s32(-sum(bm))
        self.wr(key, bm, csum=False)
    def alloc(self, near=None):
        start = near or self.root
        order = list(range(start, self.n)) + list(range(2, start))
        for k in order:
            if self.isfree(k):
                self.setfree(k, False)
                return k
        raise SystemExit('disc full')

    # directories
    def lookup(self, dirkey, name):
        k = self.rd(dirkey)[HASHTAB + hashname(name)]
        while k:
            b = self.rd(k)
            if self.getname(b, NAME).upper() == name.upper():
                return k
            k = b[HASHCHAIN]
        return 0
    def walk(self, path):
        """(directory key, last component) for a '.'-separated path"""
        parts = [p for p in path.split('.') if p]
        d = self.root
        for p in parts[:-1]:
            d = self.lookup(d, p)
            if not d or self.rd(d)[STYPE] != ST_USERDIR:
                raise SystemExit('no directory %s in %s' % (p, path))
        return d, parts[-1]
    def link(self, dirkey, key, name):
        d = self.rd(dirkey)
        h = HASHTAB + hashname(name)
        b = self.rd(key)
        b[HASHCHAIN] = d[h]
        self.wr(key, b)
        d[h] = key
        d[DAYS], d[MINS], d[TICKS] = tripos_now()
        self.wr(dirkey, d)

    def header(self, name, parent, stype, key):
        b = [0] * BS
        b[0], b[1] = T_SHORT, key
        b[DAYS], b[MINS], b[TICKS] = tripos_now()
        self.setname(b, NAME, name, 30)
        b[PARENT], b[STYPE] = parent, stype
        return b

    def mkdir(self, path):
        d, name = self.walk(path)
        if self.lookup(d, name):
            return self.lookup(d, name)
        k = self.alloc(d)
        self.wr(k, self.header(name, d, ST_USERDIR, k))
        self.link(d, k, name)
        return k

    def put(self, content, path):
        d, name = self.walk(path)
        if self.lookup(d, name):
            raise SystemExit('%s exists' % path)
        hk = self.alloc(d)
        chunks = [content[i:i+DATA] for i in range(0, len(content), DATA)]
        keys = []
        near = hk
        for _ in chunks:
            near = self.alloc(near)
            keys.append(near)
        # data blocks
        for i, (k, c) in enumerate(zip(keys, chunks)):
            b = [0] * BS
            b[0], b[1], b[2], b[3] = T_DATA, hk, i + 1, len(c)
            b[4] = keys[i + 1] if i + 1 < len(keys) else 0
            padded = c + b'\0' * (DATA - len(c))
            b[6:] = list(struct.unpack('>%di' % (BS - 6), padded))
            self.wr(k, b)
        # header and extension blocks: HT keys each, from word 77 down
        hdr = self.header(name, d, ST_FILE, hk)
        hdr[BYTESIZE] = len(content)
        hdr[4] = keys[0] if keys else 0
        blocks = [hdr]
        bkeys = [hk]
        for j in range(0, max(len(keys), 1), HT):
            part = keys[j:j+HT]
            if j:
                ek = self.alloc(bkeys[-1])
                e = [0] * BS
                e[0], e[1], e[PARENT], e[STYPE] = T_LIST, ek, hk, ST_FILE
                blocks[-1][EXTENSION] = ek
                blocks.append(e); bkeys.append(ek)
            blk = blocks[-1]
            blk[2] = len(part)
            for i, k in enumerate(part):
                blk[HASHTAB + HT - 1 - i] = k
        for k, b in zip(bkeys, blocks):
            self.wr(k, b)
        self.link(d, hk, name)

    def datakeys(self, hk):
        keys = []
        b = self.rd(hk)
        while True:
            keys += [b[HASHTAB + HT - 1 - i] for i in range(b[2])]
            if not b[EXTENSION]:
                return keys
            b = self.rd(b[EXTENSION])

    def get(self, path):
        d, name = self.walk(path)
        hk = self.lookup(d, name)
        if not hk:
            raise SystemExit('no %s' % path)
        out = b''
        for k in self.datakeys(hk):
            b = self.rd(k)
            out += struct.pack('>%di' % (BS - 6), *b[6:])[:b[3]]
        return out[:self.rd(hk)[BYTESIZE]]

    def entries(self, dirkey):
        out = []
        for h in self.rd(dirkey)[HASHTAB:HASHTAB+HT]:
            k = h
            while k:
                b = self.rd(k)
                out.append((self.getname(b, NAME), k, b))
                k = b[HASHCHAIN]
        return sorted(out, key=lambda e: e[0].upper())

def create(path, nblocks, name):
    nblocks = int(nblocks)
    open(path, 'wb').write(bytes(nblocks * BB))
    d = Disc(path)
    per = (BS - 1) * 32
    nbm = (nblocks - 2 + per - 1) // per
    if nbm > 25:
        raise SystemExit('too big for one root block\'s bitmap pages')
    bmkeys = [d.root + 1 + i for i in range(nbm)]
    r = [0] * BS
    r[0], r[3] = T_SHORT, HT
    r[BM_FLAG] = -1
    for i, k in enumerate(bmkeys):
        r[BM_PAGES + i] = k
    r[DAYS], r[MINS], r[TICKS] = tripos_now()
    r[V_DAYS], r[V_DAYS+1], r[V_DAYS+2] = tripos_now()
    r[C_DAYS], r[C_DAYS+1], r[C_DAYS+2] = tripos_now()
    d.setname(r, NAME, name, 30)
    r[STYPE] = ST_ROOT
    d.wr(d.root, r)
    # block 0: the AmigaDOS signature (OFS) and root key, so Amiga tools
    # recognise the disc; TRIPOS doesn't look at it
    d.data[0:12] = b'DOS\0' + struct.pack('>iI', 0, d.root)
    # bitmap: all free, then the root and bitmap blocks used
    for i, k in enumerate(bmkeys):
        bm = [0] * BS
        for w in range(1, BS):
            for bit in range(32):
                blk = 2 + i * per + (w - 1) * 32 + bit
                if blk < nblocks:
                    bm[w] |= 1 << bit
            bm[w] = s32(bm[w])
        bm[0] = s32(-sum(bm))
        d.wr(k, bm, csum=False)
    for k in [d.root] + bmkeys:
        d.setfree(k, False)
    d.save()

def listing(d, key=None, indent=''):
    key = key or d.root
    for name, k, b in d.entries(key):
        if b[STYPE] == ST_USERDIR:
            print('%s%-30s  dir   (key %d)' % (indent, name, k))
            listing(d, k, indent + '  ')
        else:
            print('%s%-30s %6d (key %d)' % (indent, name, b[BYTESIZE], k))

def check(d):
    bad = []
    used = {d.root} | set(d.bitmap_keys())
    def visit(dk, parent):
        b = d.rd(dk)
        if sum(b) & 0xFFFFFFFF:
            bad.append('checksum, block %d' % dk)
        for name, k, e in d.entries(dk):
            if sum(e) & 0xFFFFFFFF: bad.append('checksum, block %d' % k)
            if e[PARENT] != dk: bad.append('%s: parent %d not %d' % (name, e[PARENT], dk))
            if hashname(name) != [i for i in range(HT) if chain_has(d, dk, i, k)][0]:
                bad.append('%s: wrong hash chain' % name)
            used.add(k)
            if e[STYPE] == ST_USERDIR:
                visit(k, dk)
            else:
                ext = e[EXTENSION]
                while ext:
                    used.add(ext); ext = d.rd(ext)[EXTENSION]
                total = 0
                for seq, dkey in enumerate(d.datakeys(k), 1):
                    db = d.rd(dkey); used.add(dkey)
                    if sum(db) & 0xFFFFFFFF: bad.append('checksum, data %d' % dkey)
                    if db[0] != T_DATA or db[1] != k or db[2] != seq:
                        bad.append('%s: data block %d out of place' % (name, dkey))
                    total += db[3]
                if total != e[BYTESIZE]:
                    bad.append('%s: %d bytes in data blocks, %d in header' % (name, total, e[BYTESIZE]))
    visit(d.root, 0)
    for k in range(2, d.n):
        if (k in used) == bool(d.isfree(k)):
            bad.append('bitmap wrong for block %d' % k)
    return bad

def chain_has(d, dk, i, k):
    x = d.rd(dk)[HASHTAB + i]
    while x:
        if x == k: return True
        x = d.rd(x)[HASHCHAIN]
    return False

def main(a):
    if not a: sys.exit(__doc__)
    cmd = a[0]
    if cmd == 'create':
        create(a[1], a[2], a[3] if len(a) > 3 else 'SBC3')
        return
    d = Disc(a[1])
    if cmd == 'mkdir':
        d.mkdir(a[2]); d.save()
    elif cmd == 'put':
        d.put(open(a[2], 'rb').read(), a[3]); d.save()
    elif cmd == 'list':
        listing(d)
    elif cmd == 'get':
        open(a[3], 'wb').write(d.get(a[2]))
    elif cmd == 'check':
        bad = check(d)
        print('\n'.join(bad) if bad else 'ok: %d blocks, %d free' %
              (d.n, sum(d.isfree(k) for k in range(2, d.n))))
        sys.exit(1 if bad else 0)
    else:
        sys.exit(__doc__)

if __name__ == '__main__':
    main(sys.argv[1:])
