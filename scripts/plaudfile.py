"""Turn a downloaded NotePin recording into a playable .ogg. Works offline on a saved file.

Handles three shapes:
  1. 'PLAUD.AI' encrypted container (512-byte header, RSA-wrapped ChaCha20 key)
       segment size 0  -> body decrypts to Ogg Opus as one stream
       segment size N  -> each N-byte segment decrypts separately (counter reset) to one Opus frame
  2. Plain Ogg ('OggS'): kept as is
  3. Bare Opus frames, 80 bytes each (handshake ogg flag = 0): wrapped in Ogg

Ogg writer and header layout follow reference/plaude-archiver plaud_ble_pull.py.

Usage: .venv/bin/python scripts/plaudfile.py recordings/<file>.bin [-o out.ogg]
"""

from __future__ import annotations

import argparse
import struct
from collections import Counter
from pathlib import Path

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import padding
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms

ROOT = Path(__file__).resolve().parent.parent
PRIV = ROOT / "secrets" / "user_rsa_private.pem"
FRAME = 80  # bytes per 20 ms mono Opus frame on Plaud devices


# ----------------------------------------------------------------------------- Ogg
def _ogg_crc(data: bytes) -> int:
    crc = 0
    for b in data:
        crc ^= b << 24
        for _ in range(8):
            crc = ((crc << 1) ^ 0x04C11DB7) if crc & 0x80000000 else (crc << 1)
            crc &= 0xFFFFFFFF
    return crc


def _ogg_page(serial: int, seq: int, granule: int, packets: list[bytes], header_type: int) -> bytes:
    lacing = b""
    for p in packets:
        lacing += b"\xff" * (len(p) // 255) + bytes([len(p) % 255])
    hdr = struct.pack("<4sBBqIIIB", b"OggS", 0, header_type, granule, serial, seq, 0, len(lacing)) + lacing
    page = bytearray(hdr + b"".join(packets))
    struct.pack_into("<I", page, 22, _ogg_crc(bytes(page)))
    return bytes(page)


def wrap_ogg(frames: list[bytes], rate: int = 16000) -> bytes:
    serial = 0x504C4144
    head = b"OpusHead" + struct.pack("<BBHIhB", 1, 1, 312, rate, 0, 0)
    tags = b"OpusTags" + struct.pack("<I", 9) + b"plaud-ble" + struct.pack("<I", 0)
    out = [_ogg_page(serial, 0, 0, [head], 0x02), _ogg_page(serial, 1, 0, [tags], 0x00)]
    seq, granule = 2, 0
    for i in range(0, len(frames), 50):
        chunk = frames[i:i + 50]
        granule += 960 * len(chunk)
        out.append(_ogg_page(serial, seq, granule, chunk, 0x04 if i + 50 >= len(frames) else 0x00))
        seq += 1
    return b"".join(out)


def ogg_crc_ok(data: bytes) -> tuple[int, int]:
    """Return (pages, pages with a good CRC)."""
    pages = good = pos = 0
    while pos + 27 <= len(data) and data[pos:pos + 4] == b"OggS":
        nseg = data[pos + 26]
        size = 27 + nseg + sum(data[pos + 27:pos + 27 + nseg])
        page = bytearray(data[pos:pos + size])
        want = struct.unpack_from("<I", page, 22)[0]
        page[22:26] = b"\0\0\0\0"
        pages += 1
        good += _ogg_crc(bytes(page)) == want
        pos += size
    return pages, good


def toc_summary(frames: list[bytes]) -> Counter:
    return Counter(f[0] for f in frames if f)


# ----------------------------------------------------------------------------- container
def parse_header(data: bytes) -> dict:
    version, header_size = struct.unpack_from("<HH", data, 8)
    return {
        "version": version,
        "header_size": header_size,
        "file_type": struct.unpack_from("<H", data, 48)[0],
        "channel": struct.unpack_from("<H", data, 50)[0],
        "encrypt_type": struct.unpack_from("<H", data, 52)[0],
        "duration_s": struct.unpack_from("<I", data, 54)[0],
        "counter": struct.unpack_from("<I", data, 128)[0],
        "segment_size": struct.unpack_from("<I", data, 144)[0],
    }


def decrypt_container(data: bytes, priv_pem: bytes) -> tuple[dict, bytes | list[bytes]]:
    h = parse_header(data)
    if h["version"] != 1:
        raise ValueError(f"header version {h['version']} (only v1/RSA is implemented)")
    priv = serialization.load_pem_private_key(priv_pem, None)
    key = priv.decrypt(data[256:512], padding.PKCS1v15())[-32:]
    nonce16 = struct.pack("<I", h["counter"]) + data[132:144]
    body = data[h["header_size"]:]
    seg = h["segment_size"]
    if seg == 0:
        return h, Cipher(algorithms.ChaCha20(key, nonce16), None).decryptor().update(body)
    frames = []
    for i in range(0, len(body), seg):
        d = Cipher(algorithms.ChaCha20(key, nonce16), None).decryptor()
        frames.append(d.update(body[i:i + seg]))
    return h, frames


def to_ogg(data: bytes, priv_pem: bytes | None = None, log=print) -> bytes:
    if data[:8] == b"PLAUD.AI":
        if priv_pem is None:
            priv_pem = PRIV.read_bytes()
        h, out = decrypt_container(data, priv_pem)
        log(f"   container: {h}")
        if isinstance(out, bytes):
            if out[:4] != b"OggS":
                raise ValueError(f"segment 0 body did not decrypt to Ogg: {out[:32].hex(' ')}")
            pages, good = ogg_crc_ok(out)
            log(f"   decrypted stream is Ogg: {pages} pages, {good} with good CRC")
            return out
        short = [len(f) for f in out if len(f) != h["segment_size"]]
        log(f"   {len(out)} segments of {h['segment_size']} B (short tail: {short or 'none'}), TOC bytes {dict(toc_summary(out).most_common(4))}")
        return wrap_ogg(out)
    if data[:4] == b"OggS":
        pages, good = ogg_crc_ok(data)
        log(f"   plain Ogg: {pages} pages, {good} with good CRC")
        return data
    n = len(data) // FRAME
    frames = [data[i * FRAME:(i + 1) * FRAME] for i in range(n)]
    log(f"   bare frames: {n} × {FRAME} B (+{len(data) % FRAME} B left over), TOC bytes {dict(toc_summary(frames).most_common(4))}")
    return wrap_ogg(frames)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("file")
    ap.add_argument("-o", "--out")
    a = ap.parse_args()
    src = Path(a.file)
    out = Path(a.out) if a.out else src.with_suffix(".ogg")
    out.write_bytes(to_ogg(src.read_bytes()))
    print(f"wrote {out}")


if __name__ == "__main__":
    main()
