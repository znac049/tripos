#!/usr/bin/env python3
"""Translate the vasm (Motorola syntax) used by klib68k.asm into GNU as
syntax, so the kernel can be assembled and tested where vasm isn't
installed.  vasm is still what builds the board's image; this covers only
the constructs the kernel and sial-68k's output use.

  vasm2gas.py IN.asm OUT.s

  ; comments              -> dropped
  machine / section       -> dropped
  NAME equ EXPR           -> .equ NAME, EXPR
  cnop 0,N                -> .balign N
  dc.l / dc.w / dc.b      -> .long / .short / .byte (+ .ascii for strings)
  rept N / endr           -> .rept N / .endr
  ifd/ifnd X, else, endif -> .ifdef/.ifndef X, .else, .endif
  include / incbin "F"    -> .include / .incbin "F"
  .local labels           -> <enclosing label>__local (vasm scopes them
                             to the last ordinary label; GNU as doesn't)
  $hex                    -> 0xhex;  'c' -> its code
  Z labels (ZA1, ...)     -> ZLA1 (GNU as reads ZA0-ZA7 as registers)
"""
import re, sys

def split_comment(line):
    """Code part of a line: up to a ';' that isn't in a string."""
    q = None
    for i, c in enumerate(line):
        if q:
            if c == q: q = None
        elif c == '"':
            q = c
        elif c == "'" and i + 2 < len(line) and line[i + 2] == "'":
            pass                                # char constant: no ';' risk
        elif c == ';':
            return line[:i]
    return line

def fix_operands(t, scope):
    # outside strings only
    parts = re.split(r'("[^"]*")', t)
    for k in range(0, len(parts), 2):
        p = parts[k]
        p = re.sub(r"'(.)'", lambda m: str(ord(m.group(1))), p)
        p = re.sub(r'\$([0-9A-Fa-f]+)', r'0x\1', p)
        p = re.sub(r'(?<![\w.])\.([A-Za-z_]\w*)',
                   lambda m: '%s__%s' % (scope, m.group(1)), p)
        p = re.sub(r'\bZ([A-Z]\d+)\b', r'ZL\1', p)
        parts[k] = p
    return ''.join(parts)

def dc_bytes(ops):
    out = []
    for item in re.findall(r'"[^"]*"|[^,]+', ops):
        item = item.strip()
        if not item: continue
        out.append(' .ascii %s' % item if item.startswith('"') else ' .byte %s' % item)
    return out

def translate(text):
    out = []; scope = 'TOP'
    for raw in text.split('\n'):
        line = split_comment(raw).rstrip()
        if not line.strip():
            continue
        label = None
        m = re.match(r'^([A-Za-z_.][\w.]*):?(\s+|$)(.*)$', line)
        if m and not line[0].isspace():
            label, rest = m.group(1), m.group(3).strip()
            if re.match(r'(?i)equ\b', rest):
                out.append(' .equ %s, %s' % (label, fix_operands(rest[3:].strip(), scope)))
                continue
            if label.startswith('.'):
                label = '%s__%s' % (scope, label[1:])
            else:
                scope = label
            out.append(fix_operands(label, scope) + ':')
            line = ' ' + rest
            if not rest: continue
        s = line.strip()
        op, _, ops = s.partition(' ')
        ops = ops.strip(); lop = op.lower()
        if lop in ('machine', 'section', 'xdef', 'xref'):
            continue
        if lop == 'cnop':
            out.append(' .balign %s' % ops.split(',')[1]); continue
        if lop == 'dc.l':
            out.append(' .long %s' % fix_operands(ops, scope)); continue
        if lop == 'dc.w':
            out.append(' .short %s' % fix_operands(ops, scope)); continue
        if lop == 'dc.b':
            out.extend(dc_bytes(fix_operands(ops, scope))); continue
        if lop == 'rept':
            out.append(' .rept %s' % fix_operands(ops, scope)); continue
        if lop == 'endr':
            out.append(' .endr'); continue
        if lop == 'ifd':
            out.append(' .ifdef %s' % ops); continue
        if lop == 'ifnd':
            out.append(' .ifndef %s' % ops); continue
        if lop == 'else':
            out.append(' .else'); continue
        if lop == 'endif':
            out.append(' .endif'); continue
        if lop in ('include', 'incbin'):
            out.append(' .%s %s' % (lop, ops)); continue
        out.append(' %s %s' % (op, fix_operands(ops, scope)) if ops else ' ' + op)
    return '\n'.join(out) + '\n'

if __name__ == '__main__':
    src, dst = sys.argv[1:3]
    open(dst, 'w').write(translate(open(src, encoding='latin-1').read()))
