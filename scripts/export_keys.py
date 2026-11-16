"""Bundle the NotePin unlock material into one JSON file the Mac and iOS apps import.

Reads secrets/ (from gate2_keys.py) and writes secrets/notepin-keys.json (mode 0600):
  serial, sn_signature_b64, bind_token, private_key_pem, public_key_pem

This file unlocks the pin AND decrypts every recording. Move it to the phone with
AirDrop or Files, import it in the app, then delete the copy from Downloads/Files.

Usage: .venv/bin/python scripts/export_keys.py --serial 880XXXXXXXXXXXXX
"""

from __future__ import annotations

import argparse
import base64
import json
import os
from pathlib import Path

SECRETS = Path(__file__).resolve().parent.parent / "secrets"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--serial", required=True)
    a = ap.parse_args()
    serial = a.serial.strip().upper()
    sig = (SECRETS / "sn_signature.bin").read_bytes()
    assert len(sig) == 256, "signature must be 256 bytes"
    bundle = {
        "format": "notepin-keys/1",
        "serial": serial,
        "sn_signature_b64": base64.b64encode(sig).decode(),
        "bind_token": (SECRETS / "bind_token.txt").read_text().strip(),
        "private_key_pem": (SECRETS / "user_rsa_private.pem").read_text(),
        "public_key_pem": (SECRETS / "user_rsa_public.pem").read_text(),
    }
    out = SECRETS / "notepin-keys.json"
    fd = os.open(out, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(bundle, f, indent=2)
    print(f"wrote {out} (mode 0600). Keep it private: it decrypts all your recordings.")


if __name__ == "__main__":
    main()
