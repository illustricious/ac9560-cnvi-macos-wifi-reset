import sys, zlib, struct, hashlib
kext, oldfw = sys.argv[1], sys.argv[2]
b = open(kext, 'rb').read()
old = open(oldfw, 'rb').read()
print('kext', len(b), 'oldfw', len(old), hashlib.sha256(old).hexdigest()[:16])
# find zlib streams whose decompressed data starts with the TLV magic and matches old fw
i = 0
hits = []
while True:
    i = b.find(b'\x78\x9c', i)
    if i < 0:
        break
    d = zlib.decompressobj()
    try:
        out = d.decompress(b[i:i+8192], 16)
        if out[:8] == b'\x00\x00\x00\x00IWL\n':
            d = zlib.decompressobj()
            full = d.decompress(b[i:])
            clen = len(b[i:]) - len(d.unused_data)
            name = full[8:72].split(b'\0')[0].decode(errors='replace')
            hits.append((i, clen, len(full), name, full == old))
            print(f'off=0x{i:x} clen={clen} rawlen={len(full)} hdr={name} equals_itlwm_src_fw={full==old}')
    except zlib.error:
        pass
    i += 1

