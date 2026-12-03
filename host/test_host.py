#!/usr/bin/env python3
"""Loopback check of send.py and recv.py, no board needed."""

from __future__ import annotations

import socket
import struct
import argparse
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "spec" / "generated"))
import itch_defs as d  # noqa: E402

PORT = 26411


def mold(seq: int, msgs: list[bytes]) -> bytes:
    return struct.pack(d.MOLD_HDR_FMT, b"TESTSESS  ", seq, len(msgs)) + b"".join(
        struct.pack(">H", len(m)) + m for m in msgs)


def snap(seq: int, t_arrive: int = 0, t_commit: int = 0, bid: int = 3000000, status: int = 0) -> bytes:
    return struct.pack(d.SNAP_PACKET_FMT, d.SNAP_MAGIC, d.SNAP_VERSION, status, seq, seq + 1, seq,
                       t_arrive, t_commit, bid, 100, bid + 100, 200, 1, 2)


def test_send(tmp: Path) -> None:
    packets = [mold(1, [b"A" * 36, b"D" * 19]), mold(3, []), mold(3, [b"E" * 31]),
               struct.pack(d.MOLD_HDR_FMT, b"TESTSESS  ", 4, d.MOLD_END_OF_SESSION)]
    path = tmp / "t.mold"
    path.write_bytes(b"".join(packets))
    rx = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    rx.bind(("127.0.0.1", PORT))
    out = subprocess.run([sys.executable, HERE / "send.py", path, "--board", f"127.0.0.1:{PORT}"],
                         check=True, capture_output=True, text=True).stdout
    got = [rx.recv(2048) for _ in packets]
    assert got == packets, "send.py changed packet boundaries or bytes"
    assert out.startswith("sent 4 packets, 3 messages"), out

    path.write_bytes(mold(5, [b"A" * 36] * 39))
    big = subprocess.run([sys.executable, HERE / "send.py", path, "--board", f"127.0.0.1:{PORT}"],
                         capture_output=True, text=True)
    assert big.returncode != 0 and "over the 1472-byte datagram limit" in big.stderr, big.stderr


def test_frames(tmp: Path) -> None:
    packets = [mold(1, [b"A" * 36, b"D" * 19]), mold(3, [b"E" * 31]), mold(4, [])]
    path = tmp / "f.mold"
    path.write_bytes(b"".join(packets))
    out = tmp / "f.bin"
    subprocess.run([sys.executable, HERE / "mold_to_frames.py", path, out, "--bad-fcs", "1"],
                   check=True, capture_output=True)
    data = out.read_bytes()
    pos = 0
    for k, pkt in enumerate(packets):
        assert pos % 4 == 0, "record not 4-byte aligned"
        length, zero = struct.unpack_from(">HH", data, pos)
        f = data[pos + 4:pos + 4 + length]
        assert zero == 0 and length == max(60, 42 + len(pkt)) + 4, (k, length)
        assert f[:6] == bytes.fromhex("020000000001") and f[12:14] == b"\x08\x00"
        assert sum(struct.unpack(">10H", f[14:34])) % 0xFFFF == 0, "IP header checksum"
        assert f[42:42 + len(pkt)] == pkt, "payload"
        fcs_ok = struct.unpack("<I", f[-4:])[0] == zlib.crc32(f[:-4])
        assert fcs_ok == (k != 1), f"frame {k} FCS ok={fcs_ok}"
        pos += -(-(4 + length) // 4) * 4
    assert pos == len(data), "trailing bytes"

    path.write_bytes(mold(5, [b"A" * 36] * 39))
    big = subprocess.run([sys.executable, HERE / "mold_to_frames.py", path, out], capture_output=True, text=True)
    assert big.returncode != 0 and "over the 1472-byte datagram limit" in big.stderr, big.stderr


def run_recv(sends: list[bytes], golden: Path | None) -> tuple[int, str]:
    proc = subprocess.Popen([sys.executable, HERE / "recv.py", "--listen", f"127.0.0.1:{PORT}", "--idle", "0.3"]
                            + (["--golden", golden] if golden else []),
                            stdout=subprocess.PIPE, text=True)
    assert "listening" in proc.stdout.readline()
    tx = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    for p in sends:
        tx.sendto(p, ("127.0.0.1", PORT))
    out = proc.communicate(timeout=10)[0]
    return proc.returncode, out


def test_recv(tmp: Path) -> None:
    golden = tmp / "golden.bin"
    golden.write_bytes(b"".join(snap(i) for i in range(50)))
    board = [snap(i, 100 * i, 100 * i + 10 + i % 10) for i in range(50)]

    rc, out = run_recv(board, golden)
    assert rc == 0 and "PASS" in out and "50 compared, 0 mismatched" in out, out
    assert "latency max 19 cycles = 152 ns" in out, out

    rc, out = run_recv(board[:40], golden)
    assert rc == 1 and "0 mismatched" in out and "10 golden snapshots never arrived" in out, out

    rc, out = run_recv(board[:10] + board[11:], None)
    assert rc == 1 and "1 missing in sequence" in out and "snapshots missing" in out, out

    bad = board[:10] + board[11:]
    bad[20] = snap(21, 0, 0, bid=2999900)
    rc, out = run_recv(bad + [b"short"], golden)
    assert rc == 1, out
    assert "1 missing in sequence" in out, out
    assert "first mismatch at snap_seq 21" in out and "bid_price: board 2999900, golden 3000000" in out, out
    assert "length 5" in out and "1 mismatched" in out, out

    taint = 1 << d.SNAP_STATUS_BITS["book_tainted"]
    tainted = [snap(i, status=taint if i >= 30 else 0) for i in range(50)]
    golden.write_bytes(b"".join(tainted))
    rc, out = run_recv(tainted, golden)
    assert rc == 1 and "book tainted from snap_seq 30" in out and "0 mismatched" in out, out


def capture(payloads: list[bytes], end: bool = True) -> bytearray:
    sys.path.insert(0, str(HERE))
    from mold_to_frames import frame
    to_host = argparse.Namespace(src_mac=bytes.fromhex("020000000001"), src_ip=socket.inet_aton("192.168.10.2"),
                                 src_port=26400, board_mac=bytes.fromhex("020000000002"),
                                 board_ip=socket.inet_aton("192.168.10.1"), board_port=26401)
    out = bytearray()
    for p in payloads:
        f = frame(p, to_host)
        out += struct.pack(">H", len(f)) + f
    return out + (b"\x00\x00" if end else b"")


def run_file(buf: bytes, golden: Path, tmp: Path) -> tuple[int, str]:
    path = tmp / "out.bin"
    path.write_bytes(buf)
    r = subprocess.run([sys.executable, HERE / "recv.py", "--file", path, "--golden", golden],
                       capture_output=True, text=True)
    return r.returncode, r.stdout


def test_file(tmp: Path) -> None:
    golden = tmp / "golden.bin"
    golden.write_bytes(b"".join(snap(i) for i in range(5)))
    board = [snap(i, 100 * i, 100 * i + 12) for i in range(5)]

    rc, out = run_file(capture(board), golden, tmp)
    assert rc == 0 and "5 compared, 0 mismatched" in out and "latency max 12 cycles" in out, out

    rc, out = run_file(capture(board, end=False), golden, tmp)
    assert rc == 1 and "truncated after 5 frames" in out, out

    rc, out = run_file(capture(board) + b"\x00", golden, tmp)
    assert rc == 1 and "1 bytes after the end record" in out, out

    for offset, want in [(-1, "bad FCS"), (2 + 24, "bad IP checksum"), (2 + 0, "not addressed to the host"),
                         (2 + 37, "not addressed to the host"), (0, "tx_er set")]:
        buf = capture(board)
        at = 3 * (2 + 94) + (offset if offset >= 0 else 2 + 94 + offset)
        buf[at] ^= 0x80 if offset == 0 else 0x01
        if offset not in (-1, 0):
            f = bytes(buf[3 * 96 + 2:4 * 96 - 4])
            buf[4 * 96 - 4:4 * 96] = struct.pack("<I", zlib.crc32(f))
        rc, out = run_file(buf, golden, tmp)
        assert rc == 1 and f"frame 3: {want}" in out and "1 golden snapshots never arrived" in out, (want, out)

    short = capture(board)
    short[3 * 96:3 * 96 + 2] = struct.pack(">H", 93)
    rc, out = run_file(short, golden, tmp)
    assert rc == 1 and "frame 3: length 93" in out, out


def main() -> int:
    with tempfile.TemporaryDirectory() as t:
        test_send(Path(t))
        test_frames(Path(t))
        test_recv(Path(t))
        test_file(Path(t))
    print("PASS host loopback")
    return 0


if __name__ == "__main__":
    sys.exit(main())
