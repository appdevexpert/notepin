"""Gate 3: unlock the NotePin and run the handshake. Logs every packet both ways.

Sends only: 0xFE10 signature chunks, then (encrypted) handshake cmd 1, then battery cmd 9.
Stops on 0xFE11 unless --allow-pubkey. Never retries a rejected handshake.

Usage: .venv/bin/python scripts/gate3_handshake.py --serial 880XXXXXXXXXXXXX
"""

from __future__ import annotations

import argparse
import asyncio
import struct
import sys

from pinlink import PinLink, Stop


async def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--serial", required=True)
    ap.add_argument("--allow-pubkey", action="store_true", help="answer 0xFE11 by sending our public key")
    args = ap.parse_args()

    link = PinLink(args.serial, "gate3", allow_pubkey=args.allow_pubkey)
    rc = 0
    try:
        await link.connect()
        await asyncio.sleep(0.5)  # catch anything the pin sends unprompted
        await link.unlock()
        hs = await link.do_handshake()
        link.log(f"HANDSHAKE OK: {hs}")
        await link.send(b"\x01" + struct.pack("<H", 9), "[battery]")
        try:
            b = await link.recv_cmd({9}, 5.0)
            link.log(f"battery reply: {b.hex(' ')}")
        except asyncio.TimeoutError:
            link.log("no battery reply (not required)")
        await asyncio.sleep(2.0)  # log unsolicited packets
    except Stop as e:
        link.log(f"STOP: {e}")
        rc = 2
    except Exception as e:  # noqa: BLE001
        link.log(f"ERROR: {type(e).__name__}: {e}")
        rc = 3
    finally:
        await link.close()
        print(f"\nfull packet log: {link.log_path}")
    return rc


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
