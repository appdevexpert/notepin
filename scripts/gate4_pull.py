"""Gate 4: list recordings on the NotePin, download the newest, decode it to .ogg.

Sends only: unlock (FE10), handshake (1), list (26), download (28) and, to abort a
transfer, sync-stop (29). Never deletes. Every packet is logged (see pinlink.py).

Output: recordings/plaud_<session>.bin (exact bytes from the pin) and .ogg

Usage: .venv/bin/python scripts/gate4_pull.py --serial 880… [--session ID] [--list-only]
"""

from __future__ import annotations

import argparse
import asyncio
import datetime as dt
import shutil
import struct
import subprocess
import sys
import time
import zlib

from pinlink import ROOT, PinLink, Stop
from plaudfile import to_ogg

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


async def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--serial", required=True)
    ap.add_argument("--session", type=int, help="session id to pull (default: newest)")
    ap.add_argument("--list-only", action="store_true")
    a = ap.parse_args()

    link = PinLink(a.serial, "gate4")
    raw = None
    rc = 0
    try:
        await link.connect()
        await asyncio.sleep(0.5)
        await link.unlock()
        hs = await link.do_handshake()
        link.log(f"handshake OK, protocol {hs.get('protocol')} ogg flag {hs.get('ogg')} channels {hs.get('channels')}")

        sessions = await list_sessions(link)
        link.log(f"{len(sessions)} recording(s) on the pin:")
        for s in sessions:
            link.log(f"   session {s['sid']:>10}  {fmt_sid(s['sid'])}  {s['size']:>9} B  ~{s['size'] / 4000:6.0f} s  extra [{s['extra']}]")
        if not sessions or a.list_only:
            return 0
        pick = (next((s for s in sessions if s["sid"] == a.session), None) if a.session
                else max(sessions, key=lambda s: s["sid"]))
        if pick is None:
            raise Stop(f"session {a.session} not on the pin")
        if not 0 < pick["size"] <= MAX_BYTES:
            raise Stop(f"refusing size {pick['size']}")
        link.log(f"pulling session {pick['sid']} ({fmt_sid(pick['sid'])}, {pick['size']} B)")
        try:
            raw = await download(link, pick["sid"], pick["size"])
        except Stop:
            link.log("aborting transfer with sync-stop (cmd 29)")
            try:
                await link.send(b"\x01" + struct.pack("<H", 29), "[sync stop]")
                await link.recv_cmd({30}, 3.0)
            except Exception:  # noqa: BLE001
                pass
            raise
    except Stop as e:
        link.log(f"STOP: {e}")
        rc = 2
    except Exception as e:  # noqa: BLE001
        link.log(f"ERROR: {type(e).__name__}: {e}")
        rc = 3
    finally:
        await link.close()
        print(f"packet log: {link.log_path}")

    if raw is None:
        return rc

    REC.mkdir(exist_ok=True)
    sid = pick["sid"]
    bin_path, ogg_path = REC / f"plaud_{sid}.bin", REC / f"plaud_{sid}.ogg"
    bin_path.write_bytes(raw)
    print(f"\nsaved raw: {bin_path}  ({len(raw)} B, crc32 {zlib.crc32(raw):08x})")
    print(f"first 64 B: {raw[:64].hex(' ')}")
    print("decoding:")
    try:
        ogg_path.write_bytes(to_ogg(raw))
    except Exception as e:  # noqa: BLE001
        print(f"DECODE FAILED: {type(e).__name__}: {e}")
        return 4
    print(f"saved ogg: {ogg_path}")

    if shutil.which("ffmpeg"):
        r = subprocess.run(["ffmpeg", "-v", "error", "-i", str(ogg_path), "-f", "null", "-"],
                           capture_output=True, text=True)
        errs = [ln for ln in r.stderr.splitlines() if ln.strip()]
        print(f"ffmpeg full decode: exit {r.returncode}, {len(errs)} error line(s)")
        for ln in errs[:10]:
            print(f"   {ln}")
        r = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "stream=codec_name,sample_rate,channels:format=duration",
                            "-of", "default=nw=1", str(ogg_path)], capture_output=True, text=True)
        print("ffprobe: " + "  ".join(r.stdout.split()))
    return 0


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
