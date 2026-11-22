#!/usr/bin/env python3
"""Minimal FDT -> DTS-ish text dumper (handles NOP tags). Usage: fdt2dts.py in.dtb > out.dts"""
import struct, sys

def main(path):
    b = open(path, 'rb').read()
    magic, tot, off_struct, off_str, off_rsv, ver, lcv, bcpu, sz_str, sz_struct = struct.unpack('>10I', b[:40])
    assert magic == 0xd00dfeed
    strs = b[off_str:off_str + sz_str]
    def s(o): return strs[o:strs.index(b'\0', o)].decode()
    p = off_struct; depth = 0; out = []
    while True:
        tag = struct.unpack('>I', b[p:p+4])[0]; p += 4
        if tag == 1:
            e = b.index(b'\0', p); name = b[p:e].decode() or '/'
            p = (e + 4) & ~3
            out.append('\t' * depth + name + ' {'); depth += 1
        elif tag == 2:
            depth -= 1; out.append('\t' * depth + '};')
        elif tag == 3:
            ln, no = struct.unpack('>II', b[p:p+8]); p += 8
            v = b[p:p+ln]; p = (p + ln + 3) & ~3
            out.append('\t' * depth + fmt(s(no), v))
        elif tag == 4:
            continue
        elif tag == 9:
            break
        else:
            raise SystemExit(f'bad tag {tag}')
    print('\n'.join(out))

def fmt(n, v):
    if not v: return n + ';'
    if v[-1:] == b'\0' and all(32 <= c < 127 or c == 0 for c in v) and b'\0\0' not in v and v[0] != 0:
        return n + ' = ' + ', '.join('"%s"' % x.decode() for x in v[:-1].split(b'\0')) + ';'
    if len(v) % 4 == 0:
        return n + ' = <' + ' '.join('0x%x' % x for x in struct.unpack('>%dI' % (len(v)//4), v)) + '>;'
    return n + ' = [' + ' '.join('%02x' % c for c in v) + '];'

if __name__ == '__main__':
    main(sys.argv[1])
