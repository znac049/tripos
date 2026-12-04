#!/usr/bin/env python3
"""Wrap a flat 68030 image as an ELF executable that Mega-DOS can run.

    mkelf.py IMAGE.bin ADDRESS OUT

The image is loaded at ADDRESS (one PT_LOAD segment, read, write and
execute) and entered at its first byte, as Mega-DOS's 'load' and 'go'
do with S-records. Mega-DOS's loader (src/mega-dos/elf.c) wants a 32-bit,
big-endian, m68k ET_EXEC file with 1 to 16 program headers of 32 bytes,
segments from _PROGRAM_BASE ($40000) up, and the entry in a segment.
Typing a program's name runs it from the current directory or from bin
on any mounted file system; 'run FILE' runs it from anywhere.
"""

import struct
import sys

EHSIZE, PHENTSIZE = 52, 32
ET_EXEC, EM_68K, EV_CURRENT = 2, 4, 1
PT_LOAD = 1
PF_X, PF_W, PF_R = 1, 2, 4
PROGRAM_BASE = 0x40000


def make_elf(image, address):
    if address < PROGRAM_BASE:
        raise ValueError("Mega-DOS loads programs from $%X up" % PROGRAM_BASE)
    offset = EHSIZE + PHENTSIZE          # the image follows the headers
    ident = b"\x7fELF" + bytes([1, 2, 1, 0]) + bytes(8)  # 32-bit, MSB, v1
    ehdr = ident + struct.pack(">HHIIIIIHHHHHH",
                               ET_EXEC, EM_68K, EV_CURRENT,
                               address,          # e_entry
                               EHSIZE,           # e_phoff
                               0,                # e_shoff: no sections
                               0,                # e_flags
                               EHSIZE, PHENTSIZE, 1,
                               40, 0, 0)         # no section headers
    phdr = struct.pack(">IIIIIIII", PT_LOAD, offset, address, address,
                       len(image), len(image), PF_R | PF_W | PF_X, 4)
    return ehdr + phdr + image


def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    image = open(sys.argv[1], "rb").read()
    address = int(sys.argv[2], 0)
    open(sys.argv[3], "wb").write(make_elf(image, address))


if __name__ == "__main__":
    main()
