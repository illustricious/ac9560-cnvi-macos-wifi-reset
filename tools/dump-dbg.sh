#!/bin/zsh
# Export every DBG-* property of the itlwm IORegistry service to ~/Desktop (no sudo needed).
OUT=~/Desktop/dbg-dump-$(date +%H%M%S).txt
ioreg -r -c itlwm -l -a | python3 -I -c '
import sys, plistlib
d = plistlib.loads(sys.stdin.buffer.read())[0]
for k in sorted(x for x in d if x.startswith("DBG")):
    print("===== " + k); print(d[k])
' > "$OUT"
echo "Saved: $OUT ($(wc -c < "$OUT") bytes)"; kextstat 2>/dev/null | grep itlwm | cut -c1-120
