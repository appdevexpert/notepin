"""Gate 2: fetch the device signature and RSA key pair from your Plaud account.

Input:  secrets/pld_ut.txt  (the `pld_ut` cookie from web.plaud.ai, user token "UT")
Output (all in secrets/, mode 0600, never printed):
  sn_signature.b64 / .bin    POST /device-app/device/sn-sign   (256 bytes, static per serial)
  user_rsa_private.pem       POST /device-app/e2ee/gen_key     (written ONCE, never overwritten)
  user_rsa_public.pem
  gen_key_response.json      raw decrypted reply, as a backup
  bind_token.txt             JWT `sub`, right-padded with '0' to 32 chars

Mirrors reference/plaude-archiver PlaudAPI.swift: Bearer UT token, X-Encrypt-Response: 1,
Fernet-decrypt replies with the key built into the app, follow the -302 region redirect.

gen_key is called only when user_rsa_private.pem does not exist yet. If the server ever
rotated the pair, recordings wrapped to the old key would be lost, so the first answer is kept.

Usage: .venv/bin/python scripts/gate2_keys.py --serial 880XXXXXXXXXXXXX
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
import sys
from datetime import datetime, timezone
from pathlib import Path

import requests
from cryptography.fernet import Fernet
from cryptography.hazmat.primitives import serialization

ROOT = Path(__file__).resolve().parent.parent
SECRETS = ROOT / "secrets"
FERNET_KEY = b"8rRmMCskL3NaUiGr-UsmEEeI8NKH-ZfeGbpRGqSLpuI="  # from the Plaud app, see [ARC] doc
REGION_HOSTS = {
    "aws:ap-southeast-1": "https://api-apse1.plaud.ai",
    "aws:us-east-1": "https://api-use1.plaud.ai",
    "aws:eu-central-1": "https://api-euc1.plaud.ai",
    "aws:us-west-2": "https://api-usw2.plaud.ai",
}


def fp(b: bytes) -> str:
    """Short fingerprint, safe to print."""
    return hashlib.sha256(b).hexdigest()[:12]


def mask(s: str, keep: int = 4) -> str:
    return s[:keep] + "…" + s[-keep:] if len(s) > 2 * keep else "…"


def write_secret(name: str, data: bytes, overwrite: bool = True) -> Path:
    path = SECRETS / name
    flags = os.O_WRONLY | os.O_CREAT | (os.O_TRUNC if overwrite else os.O_EXCL)
    fd = os.open(path, flags, 0o600)
    with os.fdopen(fd, "wb") as f:
        f.write(data)
    return path


def jwt_claims(token: str) -> dict:
    part = token.split(".")[1]
    return json.loads(base64.urlsafe_b64decode(part + "=" * (-len(part) % 4)))


class Api:
    def __init__(self, token: str, host: str) -> None:
        self.token, self.host = token, host
        self.fernet = Fernet(FERNET_KEY)

    def call(self, method: str, path: str, body: dict | None = None) -> dict:
        for _ in range(2):
            r = requests.request(
                method,
                self.host + path,
                headers={
                    "Authorization": f"Bearer {self.token}",
                    "app-platform": "web",
                    "edit-from": "web",
                    "X-Encrypt-Response": "1",
                },
                json=body,
                timeout=30,
            )
            text = r.text
            if r.headers.get("x-encrypt-response") == "1":
                text = self.fernet.decrypt(text.strip().encode()).decode()
            try:
                j = json.loads(text)
            except ValueError:
                raise SystemExit(f"{path}: HTTP {r.status_code}, non-JSON reply ({len(text)} chars)")
            status = j.get("status", j.get("code"))
            if status == -302:
                api = ((j.get("data") or {}).get("domains") or {}).get("api")
                if api:
                    print(f"  region redirect → {api}")
                    self.host = api if api.startswith("http") else "https://" + api
                    continue
            j["_http"] = r.status_code
            return j
        raise SystemExit("region redirect loop")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--serial", required=True, help="16 hex chars from gate 1")
    args = ap.parse_args()
    serial = args.serial.strip().upper()
    if len(serial) != 16 or not serial.startswith("880"):
        raise SystemExit("serial must be 16 hex chars starting with 880 (NotePin)")

    tok_path = SECRETS / "pld_ut.txt"
    if not tok_path.exists():
        raise SystemExit(f"missing {tok_path}")
    token = tok_path.read_text().strip().strip('"')
    if token.lower().startswith("bearer "):
        token = token[7:].strip()

    # 1. Token claims (nothing secret printed)
    c = jwt_claims(token)
    exp = datetime.fromtimestamp(c.get("exp", 0), tz=timezone.utc) if c.get("exp") else None
    print("1. Token")
    print(f"   typ {c.get('typ')!r}  region {c.get('region')!r}  client {c.get('client_id')!r}")
    print(f"   sub {mask(str(c.get('sub', '')))}  (len {len(str(c.get('sub', '')))})  expires {exp:%Y-%m-%d}" if exp else "   no exp")
    if c.get("typ") not in (None, "UT"):
        print("   WARNING: typ is not 'UT'. sn-sign may reject a workspace token.")
    if exp and exp < datetime.now(timezone.utc):
        raise SystemExit("token expired, sign in again")
    host = REGION_HOSTS.get(c.get("region", ""), "https://api.plaud.ai")
    api = Api(token, host)
    print(f"   API host {host}")

    # 2. Device list (read-only): is this serial on the account?
    print("2. Device list")
    j = api.call("GET", "/device-app/device/list")
    devs = (j.get("data_devices") or (j.get("data") or {}).get("data_devices")
            or (j.get("data") if isinstance(j.get("data"), list) else None) or [])
    sns = [str(d.get("sn") or d.get("serial_number") or "") for d in devs if isinstance(d, dict)]
    print(f"   status {j.get('status')}  devices {len(sns)}  serial on account: {serial in sns}")
    if not sns:
        print(f"   (unparsed keys: {sorted(k for k in j if not k.startswith('_'))})")

    # 3. SN signature
    print("3. sn-sign")
    j = api.call("POST", "/device-app/device/sn-sign", {"sns": [serial]})
    sig_b64 = ((j.get("data") or {}).get("signature") or {}).get(serial)
    if j.get("status") != 0 or not sig_b64:
        raise SystemExit(f"   sn-sign failed: status {j.get('status')} msg {j.get('msg')!r}")
    sig = base64.b64decode(sig_b64)
    old = (SECRETS / "sn_signature.bin").read_bytes() if (SECRETS / "sn_signature.bin").exists() else None
    write_secret("sn_signature.b64", sig_b64.encode())
    write_secret("sn_signature.bin", sig)
    print(f"   {len(sig)} bytes  fp {fp(sig)}" + ("" if old is None else f"  same as before: {old == sig}"))
    if len(sig) != 256:
        print("   WARNING: expected 256 bytes")

    # 4. RSA key pair: fetch once, never overwrite
    print("4. gen_key")
    priv_path = SECRETS / "user_rsa_private.pem"
    if priv_path.exists():
        print("   user_rsa_private.pem already exists: NOT calling gen_key again")
    else:
        j = api.call("POST", "/device-app/e2ee/gen_key", {})
        d = j.get("data") or {}
        if j.get("status") != 0 or "private_key_base64" not in d:
            raise SystemExit(f"   gen_key failed: status {j.get('status')} msg {j.get('msg')!r}")
        write_secret("gen_key_response.json", json.dumps(j, indent=2).encode(), overwrite=False)
        write_secret("user_rsa_private.pem", base64.b64decode(d["private_key_base64"]), overwrite=False)
        write_secret("user_rsa_public.pem", base64.b64decode(d["public_key_base64"]), overwrite=False)
        print("   saved (first and only call)")
    priv = serialization.load_pem_private_key(priv_path.read_bytes(), password=None)
    pub_pem = (SECRETS / "user_rsa_public.pem").read_bytes()
    pub = serialization.load_pem_public_key(pub_pem)
    match = priv.public_key().public_numbers() == pub.public_numbers()
    der = pub.public_bytes(serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)
    print(f"   RSA-{priv.key_size}  public matches private: {match}  pub fp {fp(der)}")

    # 5. Bind token candidates
    print("5. Bind token")
    sub = str(c.get("sub", ""))
    arc = sub[:32].ljust(32, "0")
    pio = sub.removeprefix("client_user_").replace("-", "")[:32].ljust(32, "0")
    write_secret("bind_token.txt", arc.encode())
    print(f"   user_id-padded {mask(arc)}  ;  sub-normalised variant identical: {arc == pio}")
    print("   Cross-check later: app › Settings › About › tap logo 10× copies the real bindToken.")

    print("\nDone. Files in secrets/:", ", ".join(sorted(p.name for p in SECRETS.iterdir())))
    return 0


if __name__ == "__main__":
    sys.exit(main())
