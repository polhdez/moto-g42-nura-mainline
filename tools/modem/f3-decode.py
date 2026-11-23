#!/usr/bin/env python3
"""Decode a tools/modem/diag-capture.py capture into readable F3 messages.

    f3-decode.py <capture.bin> <qdsp6m.qdb> [--grep REGEX] [--raw]

qdsp6m.qdb comes from the modem partition (image/qdsp6m.qdb). It must be the
one built with the running modem firmware: the modem tags every QShrink 4
message with the low 16 bits of the database GUID, and messages with another
tag (other processors) are not decoded with it.

Packets handled:
  0x99  QShrink 4 terse message: index into the qdb + arguments (modem)
  0x98  diag-ID wrapper around one of the others
  0x79  extended message with the format and file inline
  0x92  QShrink 2/3 terse message (hash only, no database here: counted)

Output is one line per message: seconds since the first packet, source,
file:line and the formatted text. Runs of 7+ digits and 12+ hex digits are
masked unless --raw is given, as F3 text can carry IMSI, ICCID or IMEI.
"""
import argparse
import re
import struct
import sys
import zlib

FMT = re.compile(r'%([-+ #0]*)(\d+|\*)?(?:\.(\d+))?(hh|h|ll|l|L|z|j|t|q)?'
                 r'([diouxXcspeEfgG%])')
REDACT = [re.compile(r'(?<![0-9A-Za-z])[0-9]{7,}(?![0-9A-Za-z])'),
          re.compile(r'(?i)(?<![0-9a-z])(?:0x)?[0-9a-f]{12,}(?![0-9a-z])')]


def load_qdb(path):
    d = open(path, 'rb').read()
    if d[:4] == b'\x7fQDB':
        d = zlib.decompress(d[64:])
    guid, db = None, {}
    for line in d.decode('latin1').splitlines():
        if line.startswith('<GUID>'):
            guid = line.split()[1]
        if not line[:1].isdigit():
            continue
        # F3 entries are index:level:ssid:line:file:format; other sections
        # (QTrace, metrics) use other layouts and are not messages
        f = line.split(':', 5)
        if len(f) == 6 and f[0].isdigit() and f[3].isdigit():
            db[int(f[0])] = (f[4], int(f[3]), f[5])
    # packets carry the GUID's last 16 bits (…6b62 is sent as 62 6b)
    tag = int(guid.replace('-', '')[-4:], 16) if guid else None
    return tag, db


def render(fmt, args):
    it = iter(args)

    def sub(m):
        flags, width, prec, length, conv = m.groups()
        if conv == '%':
            return '%'
        try:
            v = next(it)
        except StopIteration:
            return m.group(0)
        if conv in 'di':
            if v >= 1 << 31 and v < 1 << 32:
                v -= 1 << 32
            spec = '%' + flags + (width or '') + 'd'
        elif conv in 'uo':
            spec = '%' + flags + (width or '') + ('o' if conv == 'o' else 'd')
        elif conv in 'xX':
            spec = '%' + flags + (width or '') + conv
        elif conv == 'c':
            return chr(v & 0xff) if 32 <= (v & 0xff) < 127 else '?'
        elif conv == 'p':
            return f'{v:#x}'
        elif conv == 's':
            return f'<str@{v:#x}>'
        else:
            return f'<{conv}:{v:#x}>'
        try:
            return spec % v
        except (TypeError, ValueError):
            return str(v)

    out = FMT.sub(sub, fmt)
    rest = list(it)
    if rest:
        out += ' [extra args: ' + ' '.join(f'{v:#x}' for v in rest) + ']'
    return out


def args_of(b, off, count, size):
    code = {1: 'B', 2: 'H', 4: 'I', 8: 'Q'}.get(size)
    if not code or off + count * size > len(b):
        return None
    return list(struct.unpack_from('<' + code * count, b, off))


def decode(pkt, tag, db, stats):
    """Yield (source, where, text) for one packet."""
    src = ''
    if pkt[0] == 0x98 and len(pkt) > 8:
        src = f'id{struct.unpack_from("<I", pkt, 4)[0]}'
        pkt = pkt[8:]
    c = pkt[0]
    stats[c] = stats.get(c, 0) + 1
    if c == 0x99 and len(pkt) >= 18:
        na = pkt[2]
        idx, t = struct.unpack_from('<IH', pkt, 12)
        if t != tag:
            stats['other-qdb'] = stats.get('other-qdb', 0) + 1
            return
        e = db.get(idx)
        if not e:
            stats['unknown-index'] = stats.get('unknown-index', 0) + 1
            yield 'modem' + src, '?', f'<qdb index {idx} not found>'
            return
        args = args_of(pkt, 18, na & 0x0f, na >> 4) if na else []
        if args is None:
            args = args_of(pkt, 18, (len(pkt) - 18) // 4, 4) or []
        yield 'modem' + src, f'{e[0]}:{e[1]}', render(e[2], args)
    elif c == 0x79 and len(pkt) >= 20:
        na = pkt[2]
        line, ssid = struct.unpack_from('<HH', pkt, 12)
        a = 20 + 4 * na
        args = list(struct.unpack_from(f'<{na}I', pkt, 20))
        strs = pkt[a:].split(b'\0')
        fmt = strs[0].decode('latin1')
        file = strs[1].decode('latin1') if len(strs) > 1 else '?'
        yield f'ssid{ssid}' + src, f'{file}:{line}', render(fmt, args)
    elif c == 0x92:
        return
    else:
        return


def main():
    p = argparse.ArgumentParser()
    p.add_argument('capture')
    p.add_argument('qdb')
    p.add_argument('--grep', help='only print lines matching this regex (case-insensitive)')
    p.add_argument('--raw', action='store_true', help='do not mask long numbers')
    a = p.parse_args()

    tag, db = load_qdb(a.qdb)
    d = open(a.capture, 'rb').read()
    want = re.compile(a.grep, re.I) if a.grep else None
    o, t0, stats = 0, None, {}
    while o + 12 <= len(d):
        t, n = struct.unpack_from('<dI', d, o)
        pkt = d[o + 12:o + 12 + n]
        o += 12 + n
        if t0 is None:
            t0 = t
        for src, where, text in decode(pkt, tag, db, stats):
            line = f'{t - t0:8.3f} {src:9} {where:40} {text}'
            if not a.raw:
                for r in REDACT:
                    line = r.sub('<redacted>', line)
            if want is None or want.search(line):
                print(line)
    print('# packets:', ' '.join(f'{k:#x}:{v}' if isinstance(k, int) else f'{k}:{v}'
                                 for k, v in sorted(stats.items(), key=str)),
          file=sys.stderr)


if __name__ == '__main__':
    main()
