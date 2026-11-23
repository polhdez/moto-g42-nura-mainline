#!/usr/bin/env python3
"""Record Qualcomm DIAG message (F3) packets from diag-router.

    diag-capture.py [-m MASK] [-o DIR] [--max-mb N] [--ready FILE]

Runs on the phone, as root, next to diag-router (pmaports: qcom-diag).
It connects to diag-router's local socket, turns on F3 messages for every
subsystem at the level MASK (bit 0 low, 1 medium, 2 high, 3 error, 4 fatal;
default 0x1e = medium and up), and appends every packet the router forwards
to DIR/f3-<date>.bin, as records of

    <float64 host time> <uint32 length> <packet>

diag-router keeps the mask and hands it to each processor (modem, ADSP,
CDSP) when that one connects, so starting this before rmtfs starts the modem
captures the modem's boot. Decode on the PC with tools/modem/f3-decode.py
and the modem's qdsp6m.qdb.

The modem's messages can contain SIM identifiers (IMSI, ICCID): DIR is
created 0700 and the captures 0600, root only. Do not commit captures.
"""
import argparse
import os
import signal
import socket
import struct
import sys
import time

# diag-router binds an abstract unix socket whose name is all zero bytes
# (router/unix.c copies "\0diag" with strncpy, which stops at the NUL).
DIAG_SOCK = b'\0' * 108

DIAG_CMD_EXT_MSG_CONFIG = 0x7d
DIAG_OP_GET_SSID_RANGE = 1
DIAG_OP_SET_MSG_MASK = 4
# Not DIAG_OP_SET_ALL_MSG_MASK (5): diag-router 0_git20250324 crashes on it
# with a non-zero mask (peripheral_broadcast_msg_mask(NULL) dereferences the
# NULL range). Setting each SSID range with op 4 takes the working path.
MAX_SSID_PER_RANGE = 200   # router/masks.h


def log(*a):
    print(time.strftime('%H:%M:%S'), *a, file=sys.stderr, flush=True)


def connect(timeout):
    end = time.monotonic() + timeout
    while True:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET)
        try:
            s.connect(DIAG_SOCK)
            return s
        except OSError:
            s.close()
            if time.monotonic() > end:
                raise
            time.sleep(0.2)


def main():
    p = argparse.ArgumentParser(description=__doc__.split('\n')[1])
    p.add_argument('-m', '--mask', type=lambda v: int(v, 0), default=0x1e)
    p.add_argument('-o', '--outdir', default='/var/log/hawao-diag')
    p.add_argument('--max-mb', type=int, default=256)
    p.add_argument('--ready', help='touch this file once the mask is set')
    p.add_argument('--connect-timeout', type=float, default=15)
    a = p.parse_args()

    stop = []
    for sig in (signal.SIGTERM, signal.SIGINT):
        signal.signal(sig, lambda *_: stop.append(1))

    os.umask(0o077)
    os.makedirs(a.outdir, mode=0o700, exist_ok=True)
    os.chmod(a.outdir, 0o700)
    name = os.path.join(a.outdir, time.strftime('f3-%Y%m%d-%H%M%S.bin'))
    out = os.fdopen(os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL,
                            0o600), 'wb', buffering=1 << 16)

    s = connect(a.connect_timeout)
    s.settimeout(1.0)
    s.send(struct.pack('<BB', DIAG_CMD_EXT_MSG_CONFIG, DIAG_OP_GET_SSID_RANGE))
    log(f'connected, asking for SSID ranges, writing {name}')

    pending = None   # ranges whose mask reply we still wait for
    total, counts, last = 0, {}, time.monotonic()
    limit = a.max_mb << 20
    while not stop:
        try:
            pkt = s.recv(65536)
        except socket.timeout:
            pkt = None
        except InterruptedError:
            continue
        if pkt == b'':
            log('diag-router closed the connection')
            break
        if pkt:
            if pkt[0] == DIAG_CMD_EXT_MSG_CONFIG and len(pkt) >= 8 \
                    and pkt[1] == DIAG_OP_GET_SSID_RANGE and pending is None:
                n = struct.unpack_from('<I', pkt, 4)[0]
                ranges = [struct.unpack_from('<HH', pkt, 8 + 4 * i)
                          for i in range(n)]
                pending = set()
                for first, last_ in ranges:
                    last_ = min(last_, first + MAX_SSID_PER_RANGE - 1)
                    cnt = last_ - first + 1
                    s.send(struct.pack(f'<BBHHH{cnt}I',
                                       DIAG_CMD_EXT_MSG_CONFIG,
                                       DIAG_OP_SET_MSG_MASK, first, last_, 0,
                                       *([a.mask] * cnt)))
                    pending.add(first)
                log(f'{n} SSID ranges, mask {a.mask:#x} sent for each')
            elif pkt[0] == DIAG_CMD_EXT_MSG_CONFIG and len(pkt) >= 7 \
                    and pkt[1] == DIAG_OP_SET_MSG_MASK and pending:
                first = struct.unpack_from('<H', pkt, 2)[0]
                if pkt[6] != 1:
                    log(f'mask for SSID range from {first} refused')
                pending.discard(first)
                if not pending:
                    log('all masks set')
                    if a.ready:
                        open(a.ready, 'w').close()
            out.write(struct.pack('<dI', time.time(), len(pkt)))
            out.write(pkt)
            total += len(pkt) + 12
            counts[pkt[0]] = counts.get(pkt[0], 0) + 1
            if total > limit:
                log(f'reached {a.max_mb} MiB, stopping')
                break
        now = time.monotonic()
        if now - last > 10:
            out.flush()
            last = now
            log(f'{total >> 10} KiB, packets by command:',
                ' '.join(f'{k:#04x}:{v}' for k, v in sorted(counts.items())))
    out.close()
    log(f'done, {total >> 10} KiB in {name}')


if __name__ == '__main__':
    main()
