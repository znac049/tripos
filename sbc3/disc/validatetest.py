#!/usr/bin/env python3
"""Test the SBC3 file handler's validator under qemu.

    validatetest.py STAGE3_DIR QEMU_COMMAND...

STAGE3_DIR holds tripos3-LINUX and tripos.disc (a disc made by
stage3.sh, with the commands in C). Each case damages a copy of the disc
as a reset part way through a change could (and some ways it couldn't,
to be sure the validator copes), marks it "not validated", boots TRIPOS
on it (which validates it at mount), runs VALIDATE again (no problems
should be left), and then checks the disc with tripdisc's checker. The
last case kills qemu part way through a copy. Exit 0 if every case
passes.
"""

import os
import shutil
import signal
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tripdisc as td   # noqa: E402

STAGE3 = sys.argv[1]
QEMU = sys.argv[2:]
CLEAN = os.path.join(STAGE3, 'tripos.disc')
WORK = os.path.join(STAGE3, 'vtest')


def boot(disc_path, commands, timeout=60):
    """Run TRIPOS on disc_path (as tripos.disc), with commands; its output"""
    os.makedirs(WORK, exist_ok=True)
    shutil.copy(disc_path, os.path.join(WORK, 'tripos.disc'))
    shutil.copy(os.path.join(STAGE3, 'tripos3-LINUX'), WORK)
    r = subprocess.run(QEMU + ['./tripos3-LINUX'], cwd=WORK, input=commands.encode(),
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout)
    shutil.copy(os.path.join(WORK, 'tripos.disc'), disc_path)
    return r.stdout.decode('latin1')


def key(d, path):
    dk, last = d.walk(path)
    k = d.lookup(dk, last)
    assert k, path
    return k


def dirty(d):
    root = d.rd(d.root)
    root[td.BM_FLAG] = 0
    d.wr(d.root, root)


def free_blocks(d, n):
    return [k for k in range(2, d.n) if d.isfree(k)][:n]


def case_leaked(d):
    """blocks marked used but not in use (a copy reset part way)"""
    for k in free_blocks(d, 10):
        d.setfree(k, False)


def case_lost(d):
    """a file's blocks marked free (its bitmap not yet written)"""
    hk = key(d, 'C.edit')
    for k in [hk] + d.datakeys(hk)[:5]:
        d.setfree(k, True)


def case_badext(d):
    """a file's extension pointer to a block never written"""
    hk = key(d, 'C.bcpl-cg')
    h = d.rd(hk)
    assert h[td.EXTENSION]
    h[td.EXTENSION] = free_blocks(d, 1)[0]
    d.wr(hk, h)


def case_baddata(d):
    """a data block that isn't the file's (half way through it)"""
    hk = key(d, 'C.edit')
    keys = d.datakeys(hk)
    b = d.rd(keys[20])
    b[1] = 12345                   # its header key
    d.wr(keys[20], b)


def case_badchain(d):
    """a directory's hash slot pointing at a block that's no header"""
    ck = key(d, 'C')
    c = d.rd(ck)
    for i in range(td.HT):
        if c[td.HASHTAB + i] and not d.rd(c[td.HASHTAB + i])[td.HASHCHAIN]:
            c[td.HASHTAB + i] = free_blocks(d, 1)[0]
            break
    d.wr(ck, c)


def case_twice(d):
    """a header in two directories (a rename reset part way): it stays
    only where its parent says"""
    hk = key(d, 'S.INITIAL-COMMANDS')
    name = td.Disc.getname(d.rd(hk), td.NAME)
    d.link(key(d, 'T'), hk, name)  # linked into T too; its parent is S


CASES = [case_leaked, case_lost, case_badext, case_baddata, case_badchain, case_twice]


def check(label, d_path, out):
    d = td.Disc(d_path)
    bad = td.check(d)
    root = d.rd(d.root)
    ok = not bad and root[td.BM_FLAG] == -1 and 'No problems found' in out
    print('%-14s %s' % (label, 'ok' if ok else 'FAILED'))
    if not ok:
        print(out)
        print('\n'.join(bad[:20]), 'bitmap flag', root[td.BM_FLAG])
    return ok


def main():
    allok = True
    for case in CASES:
        path = os.path.join(STAGE3, 'v-%s.disc' % case.__name__)
        shutil.copy(CLEAN, path)
        d = td.Disc(path)
        case(d)
        dirty(d)
        d.save()
        out = boot(path, 'validate\n')
        fixed = 'validated' in out and 'wasn\'t left complete' in out
        allok &= check(case.__name__[5:], path, out) and fixed
        if not fixed:
            print('  (no validation at mount)')
    # a real crash: kill qemu part way through copies
    path = os.path.join(STAGE3, 'v-crash.disc')
    shutil.copy(CLEAN, path)
    os.makedirs(WORK, exist_ok=True)
    shutil.copy(path, os.path.join(WORK, 'tripos.disc'))
    shutil.copy(os.path.join(STAGE3, 'tripos3-LINUX'), WORK)
    p = subprocess.Popen(QEMU + ['./tripos3-LINUX'], cwd=WORK, stdin=subprocess.PIPE,
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    p.stdin.write(b''.join(b'copy c.bcpl-cg to t.x%d\n' % i for i in range(40)))
    p.stdin.flush()
    time.sleep(3)
    p.send_signal(signal.SIGKILL)
    p.wait()
    shutil.copy(os.path.join(WORK, 'tripos.disc'), path)
    flag = td.Disc(path).rd(td.Disc(path).root)[td.BM_FLAG]
    out = boot(path, 'validate\nex t\n')
    allok &= check('crash', path, out)
    print('  (killed with the bitmap flag %s; %s)' % (
        flag, 'validated at mount' if 'validated' in out else 'no validation needed'))
    shutil.rmtree(WORK, ignore_errors=True)
    sys.exit(0 if allok else 1)


if __name__ == '__main__':
    main()
