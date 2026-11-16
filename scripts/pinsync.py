"""Shared recording sync helpers: list sessions and download one, over an unlocked PinLink."""

from __future__ import annotations

import asyncio
import datetime as dt
import struct
import time

from pinlink import ROOT, PinLink, Stop

REC = ROOT / "recordings"
MAX_BYTES = 64 * 1024 * 1024


def fmt_sid(sid: int) -> str:
    """Session IDs look like Unix start times; show the date when they plausibly are."""
    if 1_600_000_000 < sid < 2_100_000_000:
        return dt.datetime.fromtimestamp(sid).strftime("%Y-%m-%d %H:%M:%S")
    return "?"


async def list_sessions(link: PinLink) -> list[dict]:
    stride = 8 if link.protocol == 1 else 9 if link.protocol < 7 else 10
    req = int(time.time()) & 0xFFFFFFFF
    await link.send(b"\x01" + struct.pack("<HIIB", 26, req, 0, 0), "[list sessions]")
    entries: dict[int, dict] = {}
    total = None
    while total is None or len(entries) < total:
        try:
            p = await link.recv_cmd({26}, 15.0)
        except asyncio.TimeoutError:
            raise Stop(f"list timed out: got {len(entries)} of {total}") from None
        if len(p) < 11:
            raise Stop(f"short list reply: {p.hex(' ')}")
        rid, total, offset = struct.unpack_from("<IHH", p, 3)
        body = p[11:]
        if len(body) % stride:
            raise Stop(f"list page body {len(body)} B is not a multiple of stride {stride}: {p.hex(' ')}")
        for i in range(len(body) // stride):
            e = body[i * stride:(i + 1) * stride]
            sid, size = struct.unpack_from("<II", e, 0)
            entries[offset + i] = {"sid": sid, "size": size, "extra": e[8:].hex(" ")}
        if total == 0:
            break
    return [entries[i] for i in sorted(entries)]


async def download(link: PinLink, sid: int, size: int) -> bytes:
    await link.send(b"\x01" + struct.pack("<HIII", 28, sid, 0, size), f"[download {sid} 0..{size}]")
    try:
        head = await link.recv_cmd({28}, 15.0)
    except asyncio.TimeoutError:
        raise Stop("no download head (cmd 28) reply") from None
    if len(head) < 8 or struct.unpack_from("<I", head, 3)[0] != sid or head[7] != 0:
        raise Stop(f"download refused: {head.hex(' ')}")
    buf = bytearray()
    t0 = last_print = time.monotonic()
    while True:
        try:
            p = await link.recv(20.0)
        except asyncio.TimeoutError:
            raise Stop(f"download stalled at {len(buf)}/{size}") from None
        if p[:1] == b"\x01" and len(p) >= 3:
            cmd = struct.unpack_from("<H", p, 1)[0]
            if cmd == 29:
                crc = struct.unpack_from("<H", p, 7)[0] if len(p) >= 9 else None
                link.log(f"tail (cmd 29): {p.hex(' ')}  device crc16 {crc}  (algorithm unknown, not checked)")
                break
            continue
        if p[:1] != b"\x02" or len(p) < 10:
            continue
        psid, pos = struct.unpack_from("<II", p, 1)
        n = p[9]
        if psid != sid:
            continue
        if pos == 0xFFFFFFFF:
            code = p[10] if len(p) > 10 else None
            link.log(f"end marker, code {code}: {p.hex(' ')}")
            if code == 1:
                continue
            raise Stop(f"device stopped the transfer, code {code}")
        if pos != len(buf) or len(p) != n + 10:
            raise Stop(f"non-contiguous data: expected offset {len(buf)}, got {pos} len {n} pkt {len(p)} B")
        buf += p[10:]
        now = time.monotonic()
        if now - last_print > 1.0 or len(buf) >= size:
            rate = len(buf) / max(now - t0, 1e-3) / 1024
            print(f"\r   {len(buf)}/{size} B  {100 * len(buf) / size:5.1f}%  {rate:5.1f} KiB/s", end="", flush=True)
            last_print = now
    print()
    if len(buf) != size:
        raise Stop(f"tail arrived at {len(buf)} of {size} bytes")
    link.log(f"downloaded {size} B in {time.monotonic() - t0:.1f} s")
    return bytes(buf)
