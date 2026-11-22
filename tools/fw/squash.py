#!/usr/bin/env python3
"""Squash a split Qualcomm firmware image (name.mdt + name.bNN) into one .mbn.

Mainline remoteproc/GPU drivers load single-file .mbn images; Android ships
them split. Same idea as linux-msm/pil-squasher.

usage: squash.py <dir>/<name>.mdt <out.mbn>
"""
import os
import struct
import sys


def main(mdt_path, out_path):
    base = mdt_path[:-4]
    mdt = open(mdt_path, "rb").read()
    if mdt[:4] != b"\x7fELF":
        sys.exit(f"{mdt_path}: not an ELF")
    is64 = mdt[4] == 2
    if is64:
        e_phoff, = struct.unpack_from("<Q", mdt, 0x20)
        e_phentsize, e_phnum = struct.unpack_from("<HH", mdt, 0x36)
    else:
        e_phoff, = struct.unpack_from("<I", mdt, 0x1C)
        e_phentsize, e_phnum = struct.unpack_from("<HH", mdt, 0x2A)

    out = bytearray(mdt)
    for i in range(e_phnum):
        off = e_phoff + i * e_phentsize
        if is64:
            _, _, p_offset, _, _, p_filesz = struct.unpack_from("<IIQQQQ", mdt, off)
        else:
            _, p_offset, _, _, p_filesz = struct.unpack_from("<IIIII", mdt, off)
        if p_filesz == 0:
            continue
        seg = f"{base}.b{i:02d}"
        if os.path.exists(seg):
            data = open(seg, "rb").read()
        elif p_offset + p_filesz <= len(mdt):
            data = mdt[p_offset:p_offset + p_filesz]
        else:
            sys.exit(f"{seg} missing")
        end = p_offset + len(data)
        if len(out) < end:
            out.extend(b"\0" * (end - len(out)))
        out[p_offset:end] = data
    open(out_path, "wb").write(out)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
