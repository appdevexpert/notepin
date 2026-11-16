"""Sync everything new from the NotePin to recordings/.

One connection: unlock, handshake, list, then download every session not yet in
recordings/index.json, oldest first. Each one is saved as .bin (exact bytes) and .ogg.
A failed file stops the run (per project rule: show raw bytes before retrying), but
every file finished before it is kept and indexed. Never deletes anything on the pin.

Usage: .venv/bin/python scripts/sync_all.py --serial 880… [--dry-run]
"""

from __future__ import annotations

import argparse
import asyncio
import datetime as dt
import json
import struct
import sys
import zlib

from pinlink import PinLink, Stop
from pinsync import MAX_BYTES, REC, download, fmt_sid, list_sessions
from plaudfile import to_ogg

INDEX = REC / "index.json"


def load_index() -> dict:
    return json.loads(INDEX.read_text()) if INDEX.exists() else {}


def save_index(idx: dict) -> None:
    tmp = INDEX.with_suffix(".tmp")
    tmp.write_text(json.dumps(idx, indent=2, sort_keys=True))
    tmp.replace(INDEX)


async def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--serial", required=True)
    ap.add_argument("--dry-run", action="store_true", help="list what would be pulled, download nothing")
    a = ap.parse_args()

    REC.mkdir(exist_ok=True)
    idx = load_index()
    for b in REC.glob("plaud_*.bin"):  # adopt files pulled earlier by gate4_pull.py
        sid = b.stem.removeprefix("plaud_")
        if sid.isdigit() and sid not in idx and b.with_suffix(".ogg").exists():
            raw = b.read_bytes()
            idx[sid] = {"size": len(raw), "crc32": f"{zlib.crc32(raw):08x}", "started": fmt_sid(int(sid)),
                        "ogg": b.with_suffix(".ogg").name, "synced_at": "earlier (gate4_pull.py)"}
    save_index(idx)
    link = PinLink(a.serial, "sync")
    rc, pulled = 0, []
    try:
        await link.connect()
        await asyncio.sleep(0.5)
        await link.unlock()
        await link.do_handshake()
        sessions = await list_sessions(link)
        new = sorted((s for s in sessions if str(s["sid"]) not in idx), key=lambda s: s["sid"])
        total_b = sum(s["size"] for s in new)
        link.log(f"{len(sessions)} on pin, {len(sessions) - len(new)} already synced, "
                 f"{len(new)} new ({total_b / 1024:.0f} KiB, ~{total_b / 34 / 1024:.0f} s at 34 KiB/s)")
        for s in new:
            link.log(f"   new: {s['sid']}  {fmt_sid(s['sid'])}  {s['size']} B  ~{s['size'] / 4000:.0f} s audio")
        if a.dry_run:
            return 0
        for n, s in enumerate(new, 1):
            if not 0 < s["size"] <= MAX_BYTES:
                link.log(f"skipping {s['sid']}: size {s['size']} out of range")
                continue
            link.log(f"[{n}/{len(new)}] pulling {s['sid']} ({fmt_sid(s['sid'])})")
            try:
                raw = await download(link, s["sid"], s["size"])
            except Stop:
                try:
                    await link.send(b"\x01" + struct.pack("<H", 29), "[sync stop]")
                    await link.recv_cmd({30}, 3.0)
                except Exception:  # noqa: BLE001
                    pass
                raise
            base = REC / f"plaud_{s['sid']}"
            base.with_suffix(".bin").write_bytes(raw)
            entry = {"size": s["size"], "crc32": f"{zlib.crc32(raw):08x}", "started": fmt_sid(s["sid"]),
                     "synced_at": dt.datetime.now().isoformat(timespec="seconds")}
            try:
                base.with_suffix(".ogg").write_bytes(to_ogg(raw, log=lambda m: link.log(m)))
                entry["ogg"] = base.with_suffix(".ogg").name
            except Exception as e:  # noqa: BLE001  (raw is safe on disk; decode can be retried offline)
                entry["decode_error"] = f"{type(e).__name__}: {e}"
                link.log(f"   DECODE FAILED (raw kept): {entry['decode_error']}  first 64 B {raw[:64].hex(' ')}")
            idx[str(s["sid"])] = entry
            save_index(idx)
            pulled.append(s["sid"])
    except Stop as e:
        link.log(f"STOP: {e}")
        rc = 2
    except Exception as e:  # noqa: BLE001
        link.log(f"ERROR: {type(e).__name__}: {e}")
        rc = 3
    finally:
        await link.close()
    print(f"\npulled {len(pulled)} recording(s) this run; index has {len(idx)}. log: {link.log_path}")
    return rc


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
