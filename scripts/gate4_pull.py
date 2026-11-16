"""Gate 4: list recordings on the NotePin, download the newest, decode it to .ogg.

Sends only: unlock (FE10), handshake (1), list (26), download (28) and, to abort a
transfer, sync-stop (29). Never deletes. Every packet is logged (see pinlink.py).

Output: recordings/plaud_<session>.bin (exact bytes from the pin) and .ogg

Usage: .venv/bin/python scripts/gate4_pull.py --serial 880… [--session ID] [--list-only]
"""

from __future__ import annotations

import argparse
import asyncio
import shutil
import struct
import subprocess
import sys
import zlib

from pinlink import PinLink, Stop
from pinsync import MAX_BYTES, REC, download, fmt_sid, list_sessions
from plaudfile import to_ogg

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
