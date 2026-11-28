import sys, struct, collections
def tlvs(p):
    b = open(p, 'rb').read()
    o = 4 + 4 + 64 + 4 + 4 + 8
    out = []
    while o + 8 <= len(b):
        t, l = struct.unpack_from('<II', b, o)
        out.append((t, b[o+8:o+8+l]))
        o += 8 + ((l + 3) & ~3)
    return out
a, c = tlvs(sys.argv[1]), tlvs(sys.argv[2])
ta = collections.Counter(t for t, _ in a); tc = collections.Counter(t for t, _ in c)
print('TLV type counts differ:', {k: (ta.get(k,0), tc.get(k,0)) for k in set(ta)|set(tc) if ta.get(k,0)!=tc.get(k,0)})
SEC = {19, 20}  # SEC_RT / SEC_INIT (and paging) payload sections
nonsec_a = [(t, d) for t, d in a if t not in SEC]
nonsec_c = [(t, d) for t, d in c if t not in SEC]
da = collections.defaultdict(list); dc = collections.defaultdict(list)
for t, d in nonsec_a: da[t].append(d)
for t, d in nonsec_c: dc[t].append(d)
for t in sorted(set(da) | set(dc)):
    if da[t] != dc[t]:
        print(f'type {t}: itlwm lens={[len(x) for x in da[t]]} linux lens={[len(x) for x in dc[t]]}')
        if t == 48:  # CMD_VERSIONS: cmd u8, group u8, cmd_ver u8, notif_ver u8
            def cv(lst):
                s = set()
                for d in lst:
                    for i in range(0, len(d), 4): s.add(tuple(d[i:i+4]))
                return s
            print('  only itlwm-fw:', sorted(cv(da[t]) - cv(dc[t])))
            print('  only linux-fw:', sorted(cv(dc[t]) - cv(da[t])))
        elif len(da[t]) == len(dc[t]) == 1 and len(da[t][0]) <= 64:
            print('  itlwm', da[t][0].hex(), '\n  linux', dc[t][0].hex())
