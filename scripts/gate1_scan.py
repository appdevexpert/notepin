"""Gate 1: find the NotePin and dump its GATT table. Read-only.

Never writes a characteristic and never subscribes. It only reads characteristics
that have the 'read' property and descriptors.

Usage: .venv/bin/python scripts/gate1_scan.py [--seconds 15] [--address <uuid>]
"""

from __future__ import annotations

import argparse
import asyncio
import datetime as dt
import sys
from pathlib import Path

from bleak import BleakClient, BleakScanner

PLAUD_COMPANY = 0x005D
PLAUD_SERVICE = "00001910-0000-1000-8000-00805f9b34fb"
MODELS = {880: "NotePin", 881: "Note Pro", 882: "NotePin S", 883: "Note Pro?", 888: "Note", 860: "Plaud One"}

LOG_DIR = Path(__file__).resolve().parent.parent / "logs"


def parse_mfr(data: bytes) -> dict:
    """Parse Plaud manufacturer data as bleak returns it (company id stripped).

    The fields are length-prefixed and the NotePin leaves out the 2-byte model
    block the Note Pro sends, so anchor on the serial: a 0x08 length byte
    followed by 8 bytes whose hex starts with '8'. After the serial come one
    flags byte (0x44 on both models seen) and the protocol version u16.
    """
    out: dict = {"raw": data.hex(" ")}
    for i in range(len(data) - 11):
        if data[i] == 0x08 and data[i + 1] >> 4 == 0x8:
            serial = data[i + 1 : i + 9].hex().upper()
            out["serial"] = serial
            out["model_from_serial"] = MODELS.get(int(serial[:3]), "unknown")
            out["flags_after_serial"] = f"0x{data[i + 9]:02x}"
            out["protocol_version"] = int.from_bytes(data[i + 10 : i + 12], "little")
            if i >= 5 and data[i - 5] == 0x04 and data[i - 4] == 0x56:  # 'V' + 3-byte version
                out["fw_block"] = data[i - 4 : i].hex(" ")
            break
    return out


async def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seconds", type=float, default=15.0)
    ap.add_argument("--address", help="connect to this address instead of auto-picking")
    args = ap.parse_args()

    LOG_DIR.mkdir(exist_ok=True)
    stamp = dt.datetime.now().strftime("%Y%m%d-%H%M%S")
    log_path = LOG_DIR / f"gate1-{stamp}.txt"
    lines: list[str] = []

    def log(s: str = "") -> None:
        print(s)
        lines.append(s)

    log(f"# Gate 1 scan {dt.datetime.now().isoformat(timespec='seconds')}")
    log(f"Scanning {args.seconds:.0f}s ...")
    found = await BleakScanner.discover(timeout=args.seconds, return_adv=True)

    candidates = []
    log(f"\n{len(found)} BLE devices seen. Plaud-looking ones:")
    for address, (dev, adv) in found.items():
        name = adv.local_name or dev.name or ""
        mfr = adv.manufacturer_data or {}
        is_plaud = (
            PLAUD_COMPANY in mfr
            or "plaud" in name.lower()
            or PLAUD_SERVICE in [u.lower() for u in adv.service_uuids]
        )
        if not is_plaud:
            continue
        log(f"\n- address {address}  name {name!r}  rssi {adv.rssi}")
        log(f"  service_uuids {adv.service_uuids}")
        for cid, data in mfr.items():
            log(f"  mfr 0x{cid:04X}: {data.hex(' ')}")
            if cid == PLAUD_COMPANY:
                for k, v in parse_mfr(data).items():
                    log(f"    {k}: {v}")
        if adv.service_data:
            for u, d in adv.service_data.items():
                log(f"  service_data {u}: {d.hex(' ')}")
        if adv.tx_power is not None:
            log(f"  tx_power {adv.tx_power}")
        # The NotePin also advertises an Apple Find My identity named 'Plaud '.
        # Same GATT server, but only the 0x005D identity carries serial/protocol.
        if PLAUD_COMPANY in mfr:
            candidates.append((address, adv.rssi))

    if args.address:
        target = args.address
    elif candidates:
        target = max(candidates, key=lambda c: c[1])[0]
    else:
        log("\nNo Plaud device found. All devices with a name, for reference:")
        for address, (dev, adv) in found.items():
            n = adv.local_name or dev.name
            if n:
                log(f"  {address}  {n!r}  rssi {adv.rssi}  mfr {list((adv.manufacturer_data or {}).keys())}")
        log_path.write_text("\n".join(lines) + "\n")
        log(f"\nLog: {log_path}")
        return 1

    log(f"\nConnecting to {target} (read-only GATT dump) ...")
    try:
        async with BleakClient(target, timeout=20.0) as client:
            log(f"Connected. MTU {client.mtu_size}")
            for svc in client.services:
                log(f"\n[service] {svc.uuid}  handle {svc.handle}  ({svc.description})")
                for ch in svc.characteristics:
                    props = ",".join(ch.properties)
                    log(f"  [char] {ch.uuid}  handle {ch.handle}  props [{props}]  ({ch.description})")
                    if "read" in ch.properties:
                        try:
                            val = await client.read_gatt_char(ch)
                            txt = val.decode("utf-8", "replace") if val and all(32 <= b < 127 for b in val) else ""
                            log(f"      value ({len(val)}B): {val.hex(' ')}  {txt!r}" if txt else f"      value ({len(val)}B): {val.hex(' ')}")
                        except Exception as e:  # noqa: BLE001
                            log(f"      read failed: {type(e).__name__}: {e}")
                    for d in ch.descriptors:
                        try:
                            dv = await client.read_gatt_descriptor(d.handle)
                            log(f"    [desc] {d.uuid}  handle {d.handle}  value {dv.hex(' ')}")
                        except Exception as e:  # noqa: BLE001
                            log(f"    [desc] {d.uuid}  handle {d.handle}  read failed: {type(e).__name__}")
    except Exception as e:  # noqa: BLE001
        log(f"\nConnect/dump failed: {type(e).__name__}: {e}")
        log_path.write_text("\n".join(lines) + "\n")
        log(f"Log: {log_path}")
        return 2

    log_path.write_text("\n".join(lines) + "\n")
    log(f"\nDisconnected. Log: {log_path}")
    return 0


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
