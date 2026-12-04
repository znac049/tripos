#!/usr/bin/env python3
"""Convert Cambridge TRIPOS BCPL (c. 1976-87) to the dialect accepted by
Martin Richards' 3 Jan 2019 Cintcode BCPL compiler.

Usage:
  tripos2modern.py src  -o OUTDIR -H HDRDIR FILE...   program sources
  tripos2modern.py hdr  -H HDRDIR FILE...             header files
  -D TAG / -U TAG   switch a conditional-compilation tag on / off for
                    sources (default on: TRIPOS, 68000TRIPOS)

Sources are written to OUTDIR/<name>.b; headers to HDRDIR/<NAME>.h (the
modern compiler appends .h to a GET name and matches case exactly).

Rewrites, all outside strings, character constants and comments unless
noted:
  * '||' comments -> '//'
  * '[' ']' -> '(' ')'   (old section-bracket synonyms)
  * '\\/' -> '|', '/\\' -> '&'   (old OR / AND, rejected by the new lexer)
  * everything upper-cased (old compiler folded case; new one wants
    upper-case reserved words, and folding identifiers keeps them unique)
  * '/* */' comments: inner '/*' neutralised (new compiler nests them)
  * in strings and character constants: '*L' (linefeed) -> '*N'
  * GET names normalised: device prefix and directory components dropped,
    upper-cased ("86:g.libhdr", "BCPL.ringhdr", "SYS:SYS.BCPL.COHAND"
    -> "LIBHDR", "RINGHDR", "COHAND").
  * old reserved words the 2019 compiler has disabled: OR (as ELSE), EQ NE
    LS GR LE GE LOGOR LOGAND LSHIFT RSHIFT LV RV -> their symbols
  * ':' inside MANIFEST $( ... $) -> '='
  * tagged section brackets: '$)TAG' closes every section opened since
    '$(TAG' (old rule); the implied '$)'s are inserted
  * conditional compilation ($<T $>T, primed $<T' $>T', $~T, $$T,
    $$T := expr) resolved here for the tags given with -D/-U; skipped text
    is blanked, keeping newlines
  * multi-section files whose later sections GET the file itself (by name
    or as GET "") have the part before the first '.' line split out as
    HDRDIR/<NAME>.h, and those GETs pointed at it.  The head is blanked in
    the source so line numbers in compiler messages still match the
    original file.
Headers are converted with the default tags only (not COMMAND etc.).
"""
import os, re, sys

def conv(s):
    out = []; i = 0; n = len(s); q = None
    while i < n:
        c = s[i]
        if q:                                   # inside string / char const
            if c == '*' and i + 1 < n:
                e = s[i + 1]
                if e in 'lL': e = 'N'           # *L linefeed -> *N
                out.append('*' + e); i += 2; continue
            out.append(c)
            if c == q: q = None
            i += 1; continue
        if c == '$' and i + 1 < n and s[i + 1] in '<>$~':  # tag, maybe primed
            j = i + 2
            while j < n and (s[j].isalnum() or s[j] in '._'): j += 1
            if j < n and s[j] == "'": j += 1
            out.append(s[i:j].upper()); i = j; continue
        if c in '"\'':
            q = c; out.append(c); i += 1; continue
        if s.startswith('//', i) or s.startswith('||', i):
            j = s.find('\n', i); j = n if j < 0 else j
            out.append('//' + s[i + 2:j]); i = j; continue
        if s.startswith('/*', i):
            j = s.find('*/', i + 2); j = n if j < 0 else j + 2
            body = s[i + 2:j - 2].replace('/*', '/ *')
            if body.endswith('/'): body += ' '      # '/*/' idiom
            out.append('/*' + body + '*/'); i = j; continue
        if s.startswith('\\/', i): out.append('|'); i += 2; continue
        if s.startswith('/\\', i): out.append('&'); i += 2; continue
        if c.isalpha():                          # whole identifier
            j = i
            while j < n and (s[j].isalnum() or s[j] in '._'): j += 1
            w = s[i:j].upper()
            out.append(WORDOPS.get(w, w)); i = j; continue
        c = c.upper()
        if c == '[': c = '('
        elif c == ']': c = ')'
        out.append(c); i += 1
    return ''.join(out)

# Old reserved words that the 2019 compiler has commented out of its table.
WORDOPS = {'OR': 'ELSE', 'EQ': '=', 'NE': '~=', 'LS': '<', 'GR': '>',
           'LE': '<=', 'GE': '>=', 'LOGOR': '|', 'LOGAND': '&',
           'LSHIFT': '<<', 'RSHIFT': '>>', 'LV': '@', 'RV': '!'}

def skip_lit(s, i):
    """If s[i] starts a string, char const or comment, return its end."""
    n = len(s); c = s[i]
    if c in '"\'':
        j = i + 1
        while j < n and s[j] != c: j += 2 if s[j] == '*' else 1
        return j + 1
    if s.startswith('//', i):
        j = s.find('\n', i); return n if j < 0 else j
    if s.startswith('/*', i):
        j = s.find('*/', i + 2); return n if j < 0 else j + 2
    return None

BRA_RE = re.compile(r'\$\([A-Z0-9._]*|\{')
KET_RE = re.compile(r'\$\)[A-Z0-9._]*|\}')

def close_tagged(s):
    """Old rule: '$)TAG' closes every section opened since the matching
    '$(TAG'.  The 2019 compiler ignores tags, so add the implied '$)'s."""
    out = []; i = 0; n = len(s); stack = []
    while i < n:
        e = skip_lit(s, i)
        if e is not None:
            out.append(s[i:e]); i = e; continue
        m = BRA_RE.match(s, i)
        if m:
            stack.append(m.group()[2:]); out.append(m.group()); i = m.end(); continue
        m = KET_RE.match(s, i)
        if m:
            tag = m.group()[2:]
            if tag and tag in stack:
                while stack and stack[-1] != tag:
                    stack.pop(); out.append('$) ')
            if stack: stack.pop()
            out.append(m.group()); i = m.end(); continue
        out.append(s[i]); i += 1
    return ''.join(out)

def manifest_colons(s):
    """Inside MANIFEST $( ... $), the old ':' means '='."""
    out = []; i = 0; n = len(s); depth = 0; armed = False
    while i < n:
        e = skip_lit(s, i)
        if e is not None:
            out.append(s[i:e]); i = e; continue
        if s.startswith('MANIFEST', i) and (i == 0 or not (s[i-1].isalnum() or s[i-1] in '._')):
            armed = True; out.append('MANIFEST'); i += 8; continue
        m = BRA_RE.match(s, i)
        if m and (armed or depth):
            depth += 1; armed = False
            out.append(m.group()); i = m.end(); continue
        m = KET_RE.match(s, i)
        if m and depth:
            depth -= 1; out.append(m.group()); i = m.end(); continue
        if depth and s[i] == ':' and not s.startswith(':=', i):
            out.append('='); i += 1; continue
        out.append(s[i]); i += 1
    return ''.join(out)

DEFAULT_TAGS = {'TRIPOS', '68000TRIPOS'}
TAGASSIGN_RE = re.compile(r'^[ \t]*\$\$([A-Z0-9_.]+)[ \t]*:=[ \t]*([^\n]*)$', re.M)

TAG_RE = re.compile(r"\$([<>$~])([A-Z0-9_.]+)('?)")

def tags(text, defined):
    """Resolve Cambridge conditional compilation here, since every tag's
    value is known at conversion time (the 2019 compiler would still open
    GET files inside skipped regions).
      $<T ... $>T   kept if T on      $<T' ... $>T'  kept if T off
      $~T ... $>T   kept if T off     $$T            toggles T
      $$T := expr   (| & ~ over $$tags) sets T
    Skipped text is blanked except for newlines, so line numbers match."""
    defined = set(defined)
    def assign(m):
        expr = m.group(2).split('//')[0]
        py = re.sub(r'\$\$([A-Z0-9_.]+)',
                    lambda t: str(t.group(1) in defined), expr)
        py = py.replace('|', ' or ').replace('&', ' and ').replace('~', ' not ')
        if not re.fullmatch(r'[\s()]*((True|False|or|and|not)[\s()]*)+', py):
            raise ValueError('cannot evaluate tag expression: ' + expr)
        if eval(py, {'__builtins__': {}}): defined.add(m.group(1))
        else: defined.discard(m.group(1))
        return '// (tag) %s := %s -> %s' % (m.group(1), expr.strip(),
                                            m.group(1) in defined)
    out = []; i = 0; n = len(text); skip = None
    while i < n:
        # assignments are whole lines; only recognised when not skipping
        if skip is None and (i == 0 or text[i-1] == '\n'):
            m = TAGASSIGN_RE.match(text, i)
            if m: out.append(assign(m)); i = m.end(); continue
        e = skip_lit(text, i)
        if e is not None:
            seg = text[i:e]
            out.append(seg if skip is None else '\n' * seg.count('\n'))
            i = e; continue
        m = TAG_RE.match(text, i)
        if m:
            op, t, prime = m.groups(); key = t + prime
            if skip is not None:
                if op == '>' and key == skip: skip = None
            elif op == '$': defined ^= {t}
            elif op in '<~':
                on = t in defined
                keep = (on != bool(prime)) if op == '<' else (not on)
                if not keep: skip = t + prime if op == '<' else t
            i = m.end(); continue
        c = text[i]
        if skip is None or c == '\n': out.append(c)
        i += 1
    return ''.join(out)

def norm_get(name):
    """'86:g.libhdr' -> 'LIBHDR'; '' stays ''."""
    if not name: return name
    name = name.split(':')[-1]
    name = re.split(r'[./]', name)[-1]
    return name.upper()

GET_RE = re.compile(r'\bGET(\s+)"([^"]*)"')

def fix_gets(text, selfname=None):
    def r(m):
        g = norm_get(m.group(2))
        if selfname and g in ('', selfname): g = selfname
        return 'GET%s"%s"' % (m.group(1), g)
    return GET_RE.sub(r, text)

SEP_RE = re.compile(r'^[ \t]*\.[ \t]*$', re.M)

def split_self_header(text, name):
    """If later sections GET this file (or ""), return (head, rest)."""
    parts = SEP_RE.split(text, maxsplit=1)
    if len(parts) < 2: return None
    head, rest = parts
    gets = [norm_get(m.group(2)) for m in GET_RE.finditer(rest)]
    if not any(g in ('', name) for g in gets): return None
    if re.search(r'^\s*SECTION\s+"', head, re.M): return None
    return head, rest

def modname(path):
    b = os.path.basename(path)
    return b[:-2] if b.endswith(('.b', '.h')) else b

def read(p):
    return open(p, encoding='latin-1').read()

def write(p, t):
    with open(p, 'w', encoding='latin-1') as f: f.write(t)

def main(argv):
    mode = argv[0]; outdir = hdrdir = None; files = []
    deftags = set(DEFAULT_TAGS)
    a = iter(argv[1:])
    for x in a:
        if x == '-o': outdir = next(a)
        elif x == '-D': deftags.add(next(a).upper())
        elif x == '-U': deftags.discard(next(a).upper())
        elif x == '-H': hdrdir = next(a)
        else: files.append(x)
    for p in files:
        name = modname(p).upper()
        t = close_tagged(manifest_colons(conv(read(p))))
        if mode == 'hdr':
            write(os.path.join(hdrdir, name + '.h'), tags(fix_gets(t), deftags))
            continue
        sp = split_self_header(t, name)
        if sp:
            head, rest = sp
            write(os.path.join(hdrdir, name + '.h'), tags(fix_gets(head), deftags))
            t = '\n' * head.count('\n') + rest   # keep line numbers
        write(os.path.join(outdir, modname(p) + '.b'), tags(fix_gets(t, name), deftags))

if __name__ == '__main__':
    main(sys.argv[1:])
