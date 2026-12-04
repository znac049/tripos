#!/usr/bin/env python3
"""Binary image -> Motorola S-records for Mega-DOS's load command.

  mksrec.py IMAGE.bin ADDRESS > IMAGE.srec

S0 header, S3 data records (32 bytes each, 32-bit addresses), and an S7
record with ADDRESS as the start address, so a plain 'go' runs it.
ADDRESS is decimal, or hex with 0x or $.
"""
import os, sys

def rec(t, addr_bytes, addr, data):
    body = addr.to_bytes(addr_bytes, 'big') + bytes(data)
    count = len(body) + 1
    csum = (~(count + sum(body))) & 0xFF
    return 'S%d%02X%s%02X' % (t, count, body.hex().upper(), csum)

def main(path, address):
    a = address.replace('$', '0x')
    base = int(a, 0)
    data = open(path, 'rb').read()
    out = [rec(0, 2, 0, os.path.basename(path).encode()[:40])]
    for i in range(0, len(data), 32):
        out.append(rec(3, 4, base + i, data[i:i+32]))
    out.append(rec(7, 4, base, b''))
    sys.stdout.write('\r\n'.join(out) + '\r\n')

if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(*sys.argv[1:])
