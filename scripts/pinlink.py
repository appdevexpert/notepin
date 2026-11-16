"""Shared BLE link to the NotePin: discovery, protocol-20 unlock, session cipher, handshake.

Safety: every outgoing frame goes through `_guard`, which only allows
  - pre-handshake 0xFE10 (signature), and 0xFE12 (public key) only when explicitly enabled
  - commands 1 (handshake), 3 (state), 4 (time sync), 9 (battery), 26 (list),
    28 (download), 29 (sync stop)
Delete / format / firmware / settings-write commands cannot be sent from here.

Every packet in both directions is written to the log file (raw bytes, and plaintext once
the link is encrypted). Session key material is logged only as a fingerprint.
"""

from __future__ import annotations

import asyncio
import datetime as dt
import hashlib
import struct
import time
from pathlib import Path

from bleak import BleakClient, BleakScanner
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import padding
from cryptography.hazmat.primitives.ciphers.aead import ChaCha20Poly1305

ROOT = Path(__file__).resolve().parent.parent
SECRETS = ROOT / "secrets"
LOGS = ROOT / "logs"

PLAUD_COMPANY = 0x005D
CHAR_NOTIFY = "00002bb0-0000-1000-8000-00805f9b34fb"
CHAR_WRITE = "00002bb1-0000-1000-8000-00805f9b34fb"

FE10, FE11, FE12, FE30 = 0xFE10, 0xFE11, 0xFE12, 0xFE30
ALLOWED_CMDS = {1, 3, 4, 9, 26, 28, 29}
BLOCKED_CMDS = {5, 7, 12, 13, 30, 31, 50, 51, 52, 102, 103, 104, 105, 109, 121, 125, 128, 151}

HANDSHAKE_STATUS = {0: "OK", 1: "token mismatch", 2: "recording in progress", 3: "rejected on device",
                    4: "SSN check failed", 255: "not in pairing mode"}


class Stop(Exception):
    """A gate failed: stop and report, do not retry."""


def fp(b: bytes) -> str:
    return hashlib.sha256(b).hexdigest()[:12]


class PinLink:
    def __init__(self, serial: str, log_name: str, allow_pubkey: bool = False) -> None:
        self.serial = serial.upper()
        self.allow_pubkey = allow_pubkey
        LOGS.mkdir(exist_ok=True)
        stamp = dt.datetime.now().strftime("%Y%m%d-%H%M%S")
        self.log_path = LOGS / f"{log_name}-{stamp}.log"
        self._log = self.log_path.open("w")
        self.t0 = time.monotonic()
        self.q: asyncio.Queue[bytes] = asyncio.Queue()
        self.client: BleakClient | None = None
        self.aead: ChaCha20Poly1305 | None = None
        self.nonce = self.aad = b""
        self.tx_seq = 1  # first encrypted packet uses 2
        self.rx_seq = -1
        self.protocol = 20
        self.handshake: dict = {}

    # ------------------------------------------------------------------ logging
    def log(self, msg: str, echo: bool = True) -> None:
        line = f"{time.monotonic() - self.t0:8.3f}  {msg}"
        self._log.write(line + "\n")
        self._log.flush()
        if echo:
            print(line)

    @staticmethod
    def short(b: bytes, n: int = 48) -> str:
        h = b.hex(" ")
        return h if len(b) <= n else b[:n].hex(" ") + f" … (+{len(b) - n}B)"

    # ------------------------------------------------------------------ transport
    def _on_notify(self, _char, data: bytearray) -> None:
        raw = bytes(data)
        if self.aead is None:
            self.log(f"<- RAW   {len(raw):3d}B  {raw.hex(' ')}", echo=False)
            print(f"{time.monotonic() - self.t0:8.3f}  <- RAW   {len(raw):3d}B  {self.short(raw)}")
            self.q.put_nowait(raw)
            return
        self.log(f"<- ENC   {len(raw):3d}B  {raw.hex(' ')}", echo=False)
        try:
            plain = self.aead.decrypt(self.nonce, raw, self.aad)
        except Exception as e:  # noqa: BLE001
            self.log(f"<- UNDECRYPTABLE ({type(e).__name__}) {len(raw)}B {self.short(raw)}")
            return
        seq = struct.unpack_from("<I", plain, 0)[0]
        if seq <= self.rx_seq:
            self.log(f"<- replayed seq {seq} dropped")
            return
        self.rx_seq = seq
        pkt = plain[4:]
        quiet = pkt[:1] == b"\x02"  # file data: log to file only
        self.log(f"<- PLAIN seq {seq:<4d} {len(pkt):3d}B  {pkt.hex(' ')}", echo=False)
        if not quiet:
            print(f"{time.monotonic() - self.t0:8.3f}  <- PLAIN seq {seq:<4d} {len(pkt):3d}B  {self.short(pkt)}")
        self.q.put_nowait(pkt)

    def _guard(self, pkt: bytes) -> None:
        if self.aead is None:
            op = struct.unpack_from("<H", pkt, 0)[0]
            if op == FE10 or (op == FE12 and self.allow_pubkey):
                return
            raise Stop(f"guard: refusing pre-handshake opcode 0x{op:04X}")
        if pkt[0] != 1:
            raise Stop(f"guard: refusing outgoing frame type {pkt[0]}")
        cmd = struct.unpack_from("<H", pkt, 1)[0]
        if cmd in BLOCKED_CMDS or cmd not in ALLOWED_CMDS:
            raise Stop(f"guard: refusing cmd {cmd}")

    async def send(self, pkt: bytes, label: str = "") -> None:
        self._guard(pkt)
        assert self.client is not None
        if self.aead is None:
            self.log(f"-> RAW   {len(pkt):3d}B  {pkt.hex(' ')}  {label}", echo=False)
            print(f"{time.monotonic() - self.t0:8.3f}  -> RAW   {len(pkt):3d}B  {self.short(pkt)}  {label}")
            await self.client.write_gatt_char(CHAR_WRITE, pkt, response=True)
            return
        self.tx_seq += 1
        enc = self.aead.encrypt(self.nonce, struct.pack("<I", self.tx_seq) + pkt, self.aad)
        self.log(f"-> PLAIN seq {self.tx_seq:<4d} {len(pkt):3d}B  {pkt.hex(' ')}  {label}")
        self.log(f"-> ENC   {len(enc):3d}B  {enc.hex(' ')}", echo=False)
        await self.client.write_gatt_char(CHAR_WRITE, enc, response=True)

    async def recv(self, timeout: float) -> bytes:
        pkt = await asyncio.wait_for(self.q.get(), timeout)
        if self.aead is None and len(pkt) >= 2 and struct.unpack_from("<H", pkt, 0)[0] == FE30:
            raise Stop("device started an ECDH session (0xFE30): protocol 30, not 20")
        return pkt

    async def recv_cmd(self, want: set[int], timeout: float) -> bytes:
        deadline = time.monotonic() + timeout
        while True:
            left = deadline - time.monotonic()
            if left <= 0:
                raise asyncio.TimeoutError
            pkt = await self.recv(left)
            if len(pkt) >= 3 and pkt[0] == 1 and struct.unpack_from("<H", pkt, 1)[0] in want:
                return pkt

    # ------------------------------------------------------------------ connect
    async def connect(self, scan_seconds: float = 20.0) -> None:
        want = bytes.fromhex(self.serial)
        self.log(f"scanning for NotePin {self.serial[:3]}…{self.serial[-4:]} (0x005D adv) …")
        dev = await BleakScanner.find_device_by_filter(
            lambda d, adv: want in (adv.manufacturer_data or {}).get(PLAUD_COMPANY, b""),
            timeout=scan_seconds,
        )
        if dev is None:
            raise Stop("NotePin not found. Wake it (button) and make sure the Plaud phone app is closed.")
        self.log(f"found {dev.address} name {dev.name!r}")
        self.client = BleakClient(dev, timeout=20.0, disconnected_callback=lambda _c: self.log("** disconnected by device/OS"))
        await self.client.connect()
        self.log(f"connected, MTU {self.client.mtu_size}")
        await self.client.start_notify(CHAR_NOTIFY, self._on_notify)
        self.log("notify enabled on 2bb0")

    async def close(self) -> None:
        if self.client and self.client.is_connected:
            try:
                await self.client.stop_notify(CHAR_NOTIFY)
            except Exception:  # noqa: BLE001
                pass
            await self.client.disconnect()
        self.log("closed")
        self._log.close()

    # ------------------------------------------------------------------ unlock
    async def unlock(self) -> None:
        sig = (SECRETS / "sn_signature.bin").read_bytes()
        pub_pem = (SECRETS / "user_rsa_public.pem").read_bytes()
        priv = serialization.load_pem_private_key((SECRETS / "user_rsa_private.pem").read_bytes(), None)

        chunks: dict[int, bytes] = {}
        total: list[int | None] = [None]

        def take(p: bytes) -> None:
            if len(p) >= 4 and struct.unpack_from("<H", p, 0)[0] == FE12:
                total[0] = p[2]
                chunks[p[3]] = p[4:]

        async def next_fe(timeout: float) -> bytes:
            deadline = time.monotonic() + timeout
            while True:
                left = deadline - time.monotonic()
                if left <= 0:
                    raise asyncio.TimeoutError
                p = await self.recv(left)
                if len(p) >= 2 and struct.unpack_from("<H", p, 0)[0] in (FE11, FE12):
                    return p
                self.log(f"   (ignored non-FE packet {p[:3].hex(' ')}…)")

        async def send_chunks(op: int, blob: bytes, what: str) -> bytes | None:
            n = (len(blob) + 99) // 100
            last = None
            for i in range(n):
                await self.send(struct.pack("<HBB", op, n, i) + blob[i * 100:(i + 1) * 100], f"[{what} {i + 1}/{n}]")
                try:
                    last = await next_fe(3.0 if i < n - 1 else 10.0)
                    take(last)
                except asyncio.TimeoutError:
                    last = None
            return last

        self.log(f"step 1: SN signature {len(sig)}B fp {fp(sig)} as 0xFE10 chunks")
        rsp = await send_chunks(FE10, sig, "sig")
        if rsp is None:
            raise Stop("no 0xFE11/0xFE12 after the signature (device silent or disconnected)")
        op = struct.unpack_from("<H", rsp, 0)[0]
        if op == FE11:
            self.log("step 2: device sent 0xFE11 = 'send your public key' (first-bind style)")
            if not self.allow_pubkey:
                raise Stop("device asked for our public key (0xFE11). Stopping before sending it, by design. "
                           "Re-run with --allow-pubkey after review.")
            await send_chunks(FE12, pub_pem, "pubkey")
        else:
            self.log("step 2: device skipped 0xFE11 and is sending the session secret (already bound, same as [ARC])")
        try:
            while total[0] is None or len(chunks) < total[0]:
                take(await next_fe(10.0))
        except asyncio.TimeoutError:
            raise Stop(f"timed out waiting for session secret: {len(chunks)} of {total[0]} parts") from None
        blob = b"".join(chunks[i] for i in sorted(chunks))
        self.log(f"step 3: session secret {len(blob)}B in {len(chunks)} parts, RSA-decrypting")
        try:
            plain = priv.decrypt(blob, padding.PKCS1v15())
        except Exception as e:  # noqa: BLE001
            raise Stop(f"RSA decrypt of session secret failed ({type(e).__name__}). "
                       "The pin probably holds a different public key than our gen_key pair.") from None
        self.log(f"   decrypted {len(plain)}B (expect 80)")
        if len(plain) < 80:
            raise Stop(f"session material is {len(plain)}B, expected 80: {plain.hex(' ')}")
        aead = ChaCha20Poly1305(plain[:32])
        try:
            check = aead.decrypt(plain[32:44], plain[56:80], plain[44:56])
        except Exception:  # noqa: BLE001
            raise Stop("PLAUD.AI seal did not open with the decrypted key/nonce/AAD") from None
        if check != b"PLAUD.AI":
            raise Stop(f"seal opened to {check!r}, expected b'PLAUD.AI'")
        self.aead, self.nonce, self.aad = aead, plain[32:44], plain[44:56]
        self.log(f"step 4: seal = 'PLAUD.AI' ✔  session key fp {fp(plain[:32])}  link is now ChaCha20-Poly1305")

    # ------------------------------------------------------------------ handshake
    async def do_handshake(self) -> dict:
        token = (SECRETS / "bind_token.txt").read_text().strip()
        if len(token) != 32 or not token.isascii():
            raise Stop("bind token must be 32 ASCII chars")
        req = bytearray(b"\x01" + struct.pack("<H", 1) + bytes([2, 0, 0]) + token.encode())
        await self.send(bytes(req), "[handshake mode 0]")
        retried = False
        while True:
            try:
                rsp = await self.recv_cmd({1, 2}, 10.0)
            except asyncio.TimeoutError:
                raise Stop("no handshake reply in 10 s") from None
            cmd = struct.unpack_from("<H", rsp, 1)[0]
            if cmd == 2 and not retried:
                self.log("   device answered cmd 2 (serial check): resending handshake with mode 1 (once)")
                req[5] = 1
                retried = True
                await self.send(bytes(req), "[handshake mode 1]")
                continue
            if cmd == 2:
                raise Stop("device answered cmd 2 twice")
            break
        status = rsp[3] if len(rsp) > 3 else None
        hs = {"status": status, "status_text": HANDSHAKE_STATUS.get(status, "unknown"), "raw": rsp.hex(" ")}
        if status != 0:
            raise Stop(f"handshake rejected: status {status} ({hs['status_text']}). Raw {rsp.hex(' ')}. Not retrying.")
        if len(rsp) >= 12:
            hs.update(protocol=struct.unpack_from("<H", rsp, 4)[0], tz_h=struct.unpack_from("<b", rsp, 6)[0],
                      tz_m=rsp[7], channels=rsp[8], wifi=rsp[9], no_ns_agc=rsp[10], ogg=rsp[11])
            if len(rsp) >= 16:
                hs["fw_tail"] = rsp[-4:].hex(" ")
        self.protocol = hs.get("protocol", 20)
        self.handshake = hs
        return hs
