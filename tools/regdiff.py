#!/usr/bin/env python3 -I
"""Compare the Linux iwlwifi register-write trace with the itlwm DBG-regtrace-*.bin dumps.
usage: regdiff.py <linux trace-init-with-io.txt> <DBG-regtrace-head.bin> [--tail DBG-regtrace-tail.bin]
Both sides are normalised to a list of (space, offset, value) writes; interrupt-handling noise
(INT, INT_MASK, FH_INT, INT_PERIODIC, GP_CNTRL polling) is filtered for the sequence diff and
counted separately."""
import re, struct, sys, difflib, collections
NOISE = {0x8, 0xc, 0x10, 0x5, 0x4}           # CSR_INT, INT_MASK, FH_INT_STATUS, INT_PERIODIC, INT_COALESCING
HB_WADDR, HB_WDAT = 0x444, 0x44c

def linux(path):
    out = []
    for l in open(path, errors='ignore'):
        m = re.search(r'iowrite(32|8|_prph32): \[[^\]]*\] write (io|PRPH)\[(0x[0-9a-f]+)\] = (0x[0-9a-f]+)', l)
        if m:
            o = int(m.group(3), 16)
            out.append(('P', o & 0xfffff, int(m.group(4), 16)) if m.group(2) == 'PRPH' else ('C', o, int(m.group(4), 16)))
    return out

def macos(path):
    d = open(path, 'rb').read(); out = []; pend = None
    for t, off, val in struct.iter_unpack('<III', d[:len(d)//12*12]):
        off &= 0x7fffffff
        if off == HB_WADDR: pend = val & 0xfffff; continue
        if off == HB_WDAT and pend is not None: out.append(('P', pend, val)); pend = None; continue
        out.append(('C', off, val))
    return out

def clean(seq): return [e for e in seq if not (e[0] == 'C' and e[1] in NOISE)]
def fmt(e): return f'{e[0]} {e[1]:#08x} = {e[2]:#010x}'

L, M = linux(sys.argv[1]), macos(sys.argv[2])
print(f'linux writes={len(L)}  macos head writes={len(M)}')
for name, s in (('linux', L), ('macos', M)):
    c = collections.Counter(e[1] for e in s if e[0] == 'C' and e[1] in NOISE)
    print(name, 'noise counts:', {hex(k): v for k, v in sorted(c.items())})
Lc, Mc = clean(L), clean(M)
# compare the register set + order of first appearance (values differ by DMA addresses, so ignore values here)
def firsts(s):
    seen = {}; 
    for e in s: seen.setdefault((e[0], e[1]), len(seen))
    return list(seen)
fl, fm = firsts(Lc), firsts(Mc)
print('\n== registers only in LINUX:'); [print(' ', k[0], hex(k[1])) for k in fl if k not in set(fm)]
print('== registers only in MACOS:'); [print(' ', k[0], hex(k[1])) for k in fm if k not in set(fl)]
print('\n== order-of-first-write diff (linux -> macos), common registers only:')
cl = [k for k in fl if k in set(fm)]; cm = [k for k in fm if k in set(fl)]
for l in difflib.unified_diff([f'{k[0]} {k[1]:#x}' for k in cl], [f'{k[0]} {k[1]:#x}' for k in cm], 'linux', 'macos', lineterm='', n=1):
    print(l)
print('\n== same register, different value (first 60; DMA addresses expected to differ):')
lv = {}; mv = {}
for e in Lc: lv.setdefault((e[0], e[1]), e[2])
for e in Mc: mv.setdefault((e[0], e[1]), e[2])
n = 0
for k in fl:
    if k in mv and lv[k] != mv[k]:
        print(f'  {k[0]} {k[1]:#08x}: linux={lv[k]:#010x} macos={mv[k]:#010x}'); n += 1
        if n >= 60: break
if '--tail' in sys.argv:
    T = macos(sys.argv[sys.argv.index('--tail') + 1])
    print('\n== last 60 writes before state loss (macos tail):')
    for e in T[-60:]: print(' ', fmt(e))
