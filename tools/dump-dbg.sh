#!/bin/zsh
# Export every DBG-* property of the itlwm/AirportItlwm IORegistry node to ~/Desktop/dbg-HHMMSS/ (no sudo).
# Text properties go to dbg-dump.txt, binary ones (register-write trace) to <name>.bin.
D=~/Desktop/dbg-$(date +%H%M%S); mkdir -p $D; export OUTDIR=$D; OUT=$D/dbg-dump.txt
ioreg -l -a | python3 -I -c '
import sys, plistlib
root = plistlib.loads(sys.stdin.buffer.read())
def walk(n):
    if isinstance(n, dict):
        if any(str(x).startswith("DBG-") for x in n):
            return n
        for c in n.get("IORegistryEntryChildren", []):
            r = walk(c)
            if r: return r
    return None
d = walk(root) or {}
import os
outdir = os.environ.get("OUTDIR", ".")
for k in sorted(x for x in d if x.startswith("DBG")):
    if isinstance(d[k], bytes):
        open(os.path.join(outdir, k + ".bin"), "wb").write(d[k])
        print("===== " + k + " (binary, %d bytes -> %s.bin)" % (len(d[k]), k))
        continue
    print("===== " + k); print(d[k])
' > "$OUT"
echo "Disimpan: $OUT ($(wc -c < "$OUT") byte)"; kextstat 2>/dev/null | grep -i itlwm | cut -c1-120
