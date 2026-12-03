#!/usr/bin/env python3
"""Turn a .mold file into Ethernet frames for the ZedBoard's SD card, one frame per MoldUDP64 packet.

Each record is [u16 frame length, big-endian][u16 0][frame][zero pad to 4 bytes], so every
frame starts 4-byte aligned for the AXI DMA. A frame runs from the destination MAC through the
FCS; axis_to_gmii adds the preamble.
"""

from __future__ import annotations

import argparse
import socket
import struct
import sys
import zlib
from pathlib import Path

from send import mold_packets


def mac(text: str) -> bytes:
    b = bytes.fromhex(text.replace(":", ""))
    if len(b) != 6:
        raise argparse.ArgumentTypeError(f"{text} is not a MAC address")
    return b


def ip(text: str) -> bytes:
    return socket.inet_aton(text)


def ip_checksum(hdr: bytes) -> int:
    s = sum(struct.unpack(">10H", hdr))
    while s >> 16:
        s = (s & 0xFFFF) + (s >> 16)
    return ~s & 0xFFFF


def frame(payload: bytes, a: argparse.Namespace) -> bytes:
    hdr = bytearray(struct.pack(">BBHHHBBH4s4s", 0x45, 0, 28 + len(payload), 0, 0x4000, 64, 17, 0,
                                a.src_ip, a.board_ip))
    struct.pack_into(">H", hdr, 10, ip_checksum(bytes(hdr)))
    udp = struct.pack(">HHHH", a.src_port, a.board_port, 8 + len(payload), 0)
    f = a.board_mac + a.src_mac + b"\x08\x00" + bytes(hdr) + udp + payload
    f = f.ljust(60, b"\x00")
    return f + struct.pack("<I", zlib.crc32(f))


def record(f: bytes) -> bytes:
    r = struct.pack(">HH", len(f), 0) + f
    return r + bytes(-len(r) % 4)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("mold", type=Path)
    ap.add_argument("out", type=Path)
    ap.add_argument("--bad-fcs", type=int, action="append", default=[], metavar="N",
                    help="flip one FCS bit in frame N (0-based); repeatable")
    ap.add_argument("--count", type=int, help="stop after this many packets")
    ap.add_argument("--board-mac", type=mac, default=mac("02:00:00:00:00:01"))
    ap.add_argument("--board-ip", type=ip, default=ip("192.168.10.2"))
    ap.add_argument("--board-port", type=int, default=26400)
    ap.add_argument("--src-mac", type=mac, default=mac("02:00:00:00:00:02"))
    ap.add_argument("--src-ip", type=ip, default=ip("192.168.10.1"))
    ap.add_argument("--src-port", type=int, default=26401)
    a = ap.parse_args()

    out = bytearray()
    n = 0
    for pkt, _ in mold_packets(a.mold.read_bytes()):
        if n == a.count:
            break
        f = bytearray(frame(pkt, a))
        if n in a.bad_fcs:
            f[-1] ^= 0x01
        out += record(bytes(f))
        n += 1
    missing = [k for k in a.bad_fcs if k >= n]
    if missing:
        sys.exit(f"--bad-fcs {missing[0]}: only {n} frames")
    a.out.write_bytes(out)
    print(f"wrote {n} frames, {len(out)} bytes to {a.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
