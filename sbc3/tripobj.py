#!/usr/bin/env python3
"""TRIPOS object files from sial-68k's TRIPOS mode.

  tripobj.py check OBJ          check OBJ (e.g. made by vasm -Fbin)
  tripobj.py gas ASM [OBJ]      assemble ASM with GNU as instead of vasm,
                                insist on no relocations, check the
                                result, and write it to OBJ if given

A TRIPOS object file, as TRIPOS's 68000 code generator made them:

  T.HUNK n, n words (word 0 = n, optional 12345 + name, code,
  0, (g, offset)*, maxg), ..., T.END

Prints one line per hunk; exits 1 on any problem.  For gas, the vasm
(Motorola) text is translated: directives, comments, and Z labels (GNU
as reads ZA0-ZA7 as registers).  The gas route checks encodings,
ranges and relocations; vasm is still what builds the real thing.
"""
import os, re, struct, subprocess, sys, tempfile

def to_gas(text):
    out = []
    for line in text.split('\n'):
        if line.startswith(';') or not line.strip():
            continue
        s = line.strip()
        if s.startswith(('machine ', 'section ')):
            continue
        m = re.match(r'cnop 0,(\d+)$', s)
        if m:
            out.append(' .balign %s' % m.group(1)); continue
        if s.startswith('dc.l '):
            out.append(' .long ' + s[5:]); continue
        if s.startswith('dc.b '):
            out.append(' .byte ' + s[5:]); continue
        if s == 'illegal':
            out.append(' illegal'); continue
        out.append(line)
    # GNU as reads ZA0-ZA7 as (suppressed) registers; vasm doesn't
    return re.sub(r'\bZ([A-Z]\d+)\b', r'ZL\1', '\n'.join(out)) + '\n'

def run(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr

def main(path, objpath=None):
    src = to_gas(open(path, encoding='latin-1').read())
    with tempfile.TemporaryDirectory() as d:
        s, o, b = (os.path.join(d, x) for x in ('t.s', 't.o', 't.bin'))
        open(s, 'w').write(src)
        rc, msg = run(['m68k-linux-gnu-as', '-m68030',
                       '--register-prefix-optional', '-o', o, s])
        if rc:
            print('ASSEMBLY FAILED\n' + msg); return 1
        rc, rel = run(['m68k-linux-gnu-readelf', '-r', o])
        if 'Relocation section' in rel:
            print('RELOCATIONS LEFT\n' + rel[:2000]); return 1
        run(['m68k-linux-gnu-objcopy', '-O', 'binary', '-j', '.text', o, b])
        data = open(b, 'rb').read()
    if objpath:
        open(objpath, 'wb').write(data)
    return check_object(data)

def check_object(data):
    w = lambda i: struct.unpack('>i', data[4*i:4*i+4])[0]
    if len(data) % 4:
        print('object is not a whole number of long words'); return 1
    nw = len(data) // 4; i = 0; hunks = 0; bad = 0
    while True:
        if i >= nw:
            print('no T.END'); return 1
        t = w(i)
        if t == 1002:
            if i != nw - 1:
                print('words after T.END'); return 1
            break
        if t != 1000:
            print('expected T.HUNK at word %d, got %d' % (i, t)); return 1
        n = w(i + 1); base = i + 2
        if base + n > nw or w(base) != n:
            print('hunk %d: bad size (%d, word 0 = %d)' % (hunks, n, w(base)))
            return 1
        name = ''
        if w(base + 1) == 12345:
            ln = data[4*(base+2)]
            name = data[4*(base+2)+1:4*(base+2)+1+ln].decode('latin-1').rstrip()
        # global table, read backwards from the end, as globin does
        end = base + n
        maxg = w(end - 1); j = end - 2; pairs = []
        while j >= base and w(j) != 0:
            off, g = w(j), w(j - 1); pairs.append((g, off)); j -= 2
        # an offset is a function entry (its 7-character name, length
        # byte 7, is the 8 bytes before it) or a global label in the code
        problems = [p for p in pairs
                    if not (0 < p[0] <= maxg and 8 <= p[1] < 4*n and p[1] % 2 == 0)]
        funcs = sum(1 for p in pairs if 8 <= p[1] and data[4*base + p[1] - 8] == 7)
        if j < base or problems:
            print('hunk %d (%s): bad global table %s' % (hunks, name, problems[:3]))
            bad += 1
        print('hunk %d %-17s %6d words, %3d globals (%d functions), maxg %d' %
              (hunks, name or '(no name)', n, len(pairs), funcs, maxg))
        hunks += 1; i = base + n
    return 1 if bad else 0

if __name__ == '__main__':
    a = sys.argv[1:]
    if len(a) == 2 and a[0] == 'check':
        sys.exit(check_object(open(a[1], 'rb').read()))
    if a and a[0] == 'gas' and len(a) in (2, 3):
        sys.exit(main(*a[1:]))
    sys.exit(__doc__)
