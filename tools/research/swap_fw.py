import sys, zlib, hashlib
src_bin, new_fw, old_fw, out_bin = sys.argv[1:5]
OFF, OLD_CLEN = 0x66b8f0, 630438
b = bytearray(open(src_bin, 'rb').read())
old = open(old_fw, 'rb').read()
new = open(new_fw, 'rb').read()

# 1. confirm the slot really holds the old 9000-46 firmware
d = zlib.decompressobj()
cur = d.decompress(bytes(b[OFF:OFF + OLD_CLEN]))
assert d.eof and cur == old, 'slot does not contain expected old firmware'

# 2. compress new firmware (zlib wrapper, like itlwm's zlib.compress)
comp = zlib.compress(new, 9)
print('new compressed', len(comp), 'slot', OLD_CLEN, 'free', OLD_CLEN - len(comp))
assert len(comp) <= OLD_CLEN, 'does not fit'
assert len(new) <= OLD_CLEN * 4, 'itlwm buffer (size*4) too small'

# 3. write + zero pad (fwList size stays OLD_CLEN; inflate stops at stream end)
b[OFF:OFF + OLD_CLEN] = comp + bytes(OLD_CLEN - len(comp))

# 4. emulate itlwm uncompressFirmware(source=slot, sourceLen=OLD_CLEN, Z_FINISH)
d = zlib.decompressobj()
got = d.decompress(bytes(b[OFF:OFF + OLD_CLEN]))
assert d.eof and got == new, 'verification failed'

# 5. nothing else changed
orig = open(src_bin, 'rb').read()
assert len(orig) == len(b)
diff = [i for i in range(0, len(b), 4096) if orig[i:i+4096] != b[i:i+4096]]
assert all(OFF - 4096 < i < OFF + OLD_CLEN for i in diff), 'changes outside slot'

# 6. OpenCore Kernel>Patch Find patterns: occurrence counts must be unchanged
pats = {
    5: '0f840600000066c745e8010031c9488b75f0488d45e8488b7dd8ba77000000',
    6: '83b878900f00000f850c000000c745fc00000000',
    7: '48638960680000c78488d8ef0c000f000000',
}
for k, h in pats.items():
    p = bytes.fromhex(h)
    print(f'patch[{k}] occurrences orig={orig.count(p)} new={bytes(b).count(p)}')
    assert orig.count(p) == bytes(b).count(p)

open(out_bin, 'wb').write(b)
print('sha256 new itlwm binary', hashlib.sha256(b).hexdigest())
