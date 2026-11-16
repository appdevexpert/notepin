# Plaud BLE protocol notes (from the three reference repos)

Sources, all cloned into `reference/`:

| Tag | Repo | Commit | Tested on |
|---|---|---|---|
| **[ARC]** | roopen219/plaude-archiver: `PLAUD_NOTE_PRO_PROTOCOL.md`, `DEVICE_OPERATIONS.md` | e87f345 | Note Pro (881), protocol 20, fw 1.0.0. Some notes on the original Note (888) from issue #1 |
| **[PIO]** | Nurozen/plaudio: `docs/protocol.md`, `plaudio/provision.py` | c5c3594 | Note Pro (881), protocol 20 |
| **[HLA]** | hardware-liberation-army/plaude-hla: `docs/protocol/*.md`, `docs/key-acquisition.md` | 6861371 | Note Pro. Mostly from APK decompiles. Less hardware testing |

**None of them was tested on a NotePin (serial prefix `880`).** plaudio says outright that the Note Pin is not supported.
Where the sources disagree, I note it below. As a rule I trust **[PIO]/[ARC] hardware observations** over **[HLA] decompile tables**.

All integers are little-endian.

---

## 1. Discovery and GATT

| UUID | Role |
|---|---|
| `00001910-0000-1000-8000-00805f9b34fb` | Plaud service |
| `00002bb0-0000-1000-8000-00805f9b34fb` | Notify (device → host). Subscribe here |
| `00002bb1-0000-1000-8000-00805f9b34fb` | Write with response (host → device) |
| `0000180f-…` / `00002a19-…` | Standard battery service / level |

- MTU 247 on macOS. One notification = one protocol packet [PIO].
- Advertised name on the Note Pro: `Plaud Note Pro`. The NotePin's name is not known yet.
- Manufacturer data, company ID `0x005D`. bleak strips the company ID, so offsets below are **as bleak returns them** (subtract 2 from [PIO]'s table):

| bleak offset | Size | Meaning |
|---|---|---|
| 0 | 1 | `0x02` |
| 1 | 2 | project/model u16 (`0x0371` = 881 Note Pro). **NotePin should be 880 = `0x0370`** |
| 3 | 1 | `0x04` |
| 4 | 4 | unknown |
| 8 | 1 | `0x08` (serial length) |
| 9 | 8 | serial → 16 uppercase hex chars. First 3 = model |
| 17 | 1 | unknown (possibly bind flag) |
| 18 | 2 | **protocol version u16**. Note Pro = 20 (`14 00`) |

Model from serial prefix [ARC]: `880` NotePin, `882` NotePin S, `881` Note Pro, `888` Note, `860` Plaud One.

**Protocol version decides everything downstream:**

| Version | Link security | Status in refs |
|---|---|---|
| < 20 | Plaintext. Handshake token only | Code paths exist. Not hardware-tested |
| 20 | RSA key exchange → ChaCha20-Poly1305 | **Works end to end on Note Pro** |
| 30 | ECDH P-256 + device/app signatures (Plaud One) | Not implemented anywhere |

---

## 2. Framing

- Command (both directions): `[0x01][cmd u16][payload]`. [ARC] says the app trims trailing zero bytes.
- Device → host types: `1` command response/event, `2` file data, `4` speed test, `5` device log.
- Pre-handshake frames (before encryption) have **no type byte**: `[opcode u16][total u8][index u8][≤100 payload bytes]`.
- Responses are matched on the response cmd ID. This is usually the request ID, but not always. Sync stop is request 29, ack 30.

---

## 3. Key acquisition (cloud, one time)

Three values come from Plaud's cloud. After that, everything is offline [ARC].

| Item | What it is | Lifetime |
|---|---|---|
| **SN signature** | 256-byte RSA-2048 signature over the serial, made by Plaud's server key. The firmware has Plaud's public key | Static. A refetch 3 h later gave identical bytes [ARC]. Can be replayed forever |
| **User RSA key pair** | RSA-2048 PEM from `gen_key` | Tied to the account. Same pair returned on repeat calls [HLA], but **not guaranteed**. See the warning below |
| **Bind token** | 32 ASCII chars, sent in the handshake | Fixed at bind time |

### Three different API routes in the refs

**A. Consumer API [ARC]: simplest, and tested on hardware.**
- Auth: the **user token** (`typ: UT`). On web.plaud.ai this is the `pld_ut` cookie. Header `Authorization: Bearer <token>`, plus `X-Encrypt-Response: 1`.
- Regional host: if the API answers `status: -302`, follow the domain it gives (e.g. `api-apse1.plaud.ai`, `api-euc1.plaud.ai`).
- `POST /device-app/device/sn-sign` `{"sns": ["<serial>"]}` → `data.signature[serial]` (base64, 256 bytes).
- `POST /device-app/e2ee/gen_key` `{}` → `data.private_key_base64` / `public_key_base64` (base64 of PEM text).
- Encrypted responses are Fernet tokens. The key is built into the app (see [ARC] doc, "Cloud API").

**B. Older/alternate paths [HLA]:** `POST /device/sn-sign`, `POST /e2ee/gen_key` on `api*.plaud.ai`. Login via `POST /auth/access-token` (form `username`, `password`). These may be older aliases of A.

**C. Partner SDK [PIO]:** `platform-us.plaud.ai/developer/api/open/partner/sdk/{sn-sign,gen-key}`. Needs Embedded SDK app credentials from portal.plaud.ai. The sn-sign body is `{"type": "notepin", "sn": ...}`. plaudio reports that web.plaud.ai tokens are **rejected** here. That applies to the partner endpoint only, not to route A.

### Bind token: the sources disagree on how it is derived
- [ARC]: your Plaud `user_id`, right-padded with `'0'` to 32. Hidden in the app: Settings › About, tap the logo 10×, which copies `userId`/`bindToken`.
- [PIO]: the JWT `sub` claim, minus any `client_user_` prefix, with `-` removed, padded or truncated to 32.
- These may give the same value for a consumer account. **The token must match the one the Plaud app bound with.** The hidden-copy trick in the app is the authoritative source.

### Can the RSA key be generated locally? Conflict
- [HLA] `key-exchange.md`: yes, any key works. The device encrypts to whatever key is sent in `0xFE12`. (Inferred from a TS port, not from a hardware test.)
- [PIO] **observed**: a locally generated key is **rejected**. The device's reply does not decrypt under it.
- [ARC] **observed**: an already-bound Note Pro **skipped `0xFE11`** and sent the secret directly. That means it encrypted to a public key it had **stored at bind time**.
- **Conclusion:** a bound device stores the account's public key. We need the **cloud `gen_key` pair that the Plaud app bound with**. A local key will not work on a device that is already bound.

### ⚠️ gen_key risk
The name suggests it might make a new pair. [ARC]: the app only calls it when it has no saved key. [HLA]: the same key came back consistently. If it ever rotated, recordings wrapped to the old key would be unreadable without the old private key. **Save the first response and never overwrite it.**

---

## 4. Unlock and handshake (protocol 20)

1. Connect. Enable notify on `0x2BB0`.
2. Send the SN signature as `0xFE10` chunks: `[10 FE][total][index][≤100 bytes]`. 256 bytes → 3 chunks. Raw, no `0x01` prefix.
   - A bogus signature makes the device **disconnect** [PIO].
3. The device replies with either:
   - `0xFE11` ("send your key", first bind). The host then sends the public key PEM text as `0xFE12` chunks, **or**
   - `0xFE12` chunks straight away (already bound) [ARC].
4. Join the device's `0xFE12` data in index order (256 bytes). RSA-decrypt with PKCS#1 v1.5 → 80 bytes:
   `key[0:32] | nonce[32:44] | aad[44:56] | seal("PLAUD.AI")[56:80]`.
   Open the seal with ChaCha20-Poly1305(key, nonce, aad). It must give `PLAUD.AI`.
5. **Session cipher:** every later packet in both directions is `ChaCha20-Poly1305(key, nonce, aad)` over `[seq u32][frame]`. The nonce is fixed for the session.
   - Host seq starts at **2** and goes up by 1 per packet.
   - Device seq must strictly increase. Drop any packet that doesn't.
6. **Handshake** (cmd 1, encrypted): `01 01 00 | 02 00 | mode | token[32]`.
   - `mode` = 0. It is absent below protocol 3.
   - If the device answers cmd 2 (serial info) instead, resend once with mode = 1.
   - Token is 32 chars for protocol ≥ 9, else 16.
7. Handshake reply (cmd 1):
   - `@3` status: 0 OK, 1 token mismatch, 2 recording in progress, 3 user rejected, 4 SSN check failed, 255 not in pairing mode.
   - `@4` protocol version u16. `@6/7` timezone h/m. `@8` channels. `@9` Wi-Fi. `@10` no NS/AGC. `@11` Ogg flag. Last 4 bytes: firmware type + version.
   - Note Pro example: `01 01 00 00 14 00 05 1e 01 01 00 01 56 00 07 01`.
   - **Never retry a rejected handshake blindly** [PIO]. On a factory-fresh device the first handshake **binds** it to the token sent.
8. Optional: time sync, cmd 4 `[unix u32][tz_h i8][tz_m i8]`.

Below protocol 20 (plaintext): skip steps 2–5. Handshake as in step 6.

---

## 5. File listing (cmd 26)

- Request: `[request_id/now u32][start_cursor u32][flag u8]`.
- Reply pages, possibly repeated or out of order: `01 1a 00 | request_id u32 (echoed) | total u16 | offset u16 | entries…` (entries start at byte 11).
- **Entry stride depends on the protocol version. The sources conflict:**
  - [PIO] (observed) and [ARC]: **10 bytes for ≥ 7** (`session u32, size u32, tz/attr u8, scene u8`), 9 for 2–6, 8 for 1.
  - [HLA] decompile: the reverse (8 for ≥ 7). **Trust the observed value.** On a NotePin, check that `(len-11) % stride == 0`.
- `session_id` = recording start time in Unix seconds. `size` is in bytes. Collect pages until `total` is reached. Dedupe by ID.

---

## 6. Transfer (cmd 28 → type 2 → cmd 29 tail)

- Request: `[session_id u32][start u32][end u32]`. Use `end = 0` for open-ended, or `end = size` for bounded.
  ([HLA] calls the middle field `uid` and the last `fileSize`. Same bytes, different names.)
- Head reply: `01 1c 00 | session u32 | status u8`. Status 0 = OK, > 0 = refused.
- Data (type 2, protocol ≥ 7): `[02][session u32][offset u32][len u8][data]`. Protocol < 7 has no session field.
  - `offset == 0xFFFFFFFF`: end/status marker. The code byte follows. Code 1 = normal end.
  - If the offset jumps ahead: stop (cmd 29), wait for ack 30, and restart from the last good offset.
- Tail: `01 1d 00 | session u32 | crc u16`. The CRC algorithm is unknown and has been seen as `0xFFFF`. Validate Ogg page CRCs instead.
- Stop sync: host sends **cmd 29**, device acks with **cmd 30**.
- Resume works: start at a nonzero offset gave matching bytes [ARC].
- Note Pro speed: ~4.6 KB/s live. Backlog transfers are faster.

---

## 7. Decryption (`PLAUD.AI` container)

The downloaded file is not Ogg. It is a 512-byte header plus an encrypted body.

| Offset | Size | Field |
|---|---|---|
| 0 | 8 | `PLAUD.AI` |
| 8 | 2 | version: 1 = RSA, 2 = ECDH (protocol 30) |
| 10 | 2 | header size (512) |
| 12 | 4 | crc |
| 16 | 32 | user ID |
| 48/50/52 | 2 each | file type, channels, encrypt type |
| 54 | 4 | duration s |
| 58 | 16 | file UUID |
| 128 | 4 | ChaCha20 initial counter (0) |
| 132 | 12 | ChaCha20 nonce |
| 144 | 4 | **segment size**: 0 on Note Pro, **80 on the original Note** |
| 256 | 256 | RSA-2048 PKCS#1 v1.5 wrapped 32-byte file key (use the last 32 bytes if the result is longer) |
| 512… | | body |

Steps (version 1):
1. `file_key = RSA_decrypt(header[256:512], gen_key private key)`.
2. In Python `cryptography`, ChaCha20 takes a 16-byte nonce = `counter u32 LE || nonce[12]`. That is the same as `header[128:144]`.
3. If segment size is 0: decrypt the whole body as one stream → **Ogg Opus** (starts with `OggS`).
4. If segment size is > 0: decrypt each segment separately, **with the counter reset to 0 for each**. The result is **bare Opus frames**, one per segment (TOC `0xB8`/`0xB9`, 16 kHz mono, 20 ms CELT). These must be **wrapped in Ogg** ourselves.
5. Raw ChaCha20 has no authentication tag. Accept the output only if the Ogg CRCs check out, or if every frame has a valid TOC.

Version 2 (ECDH) files: `keyCipher[0:65]` is an ephemeral P-256 public key, `[65:97]` the wrapped key, HKDF info `plaud-v2:audio-encrypt`. Nobody has implemented this.

---

## 8. Safety: commands we must never send

The sources disagree on IDs (e.g. delete is 30 in [PIO]/[HLA] and 31 in [ARC] `DEVICE_OPERATIONS.md`). **We block all of them.**

| cmd | Believed meaning |
|---|---|
| 5 | Unbind / depair ([HLA]'s table calls 5 "SetRecordSwitch". Treat it as dangerous) |
| 7 | Reset password |
| 8 with byte 3 = 2 | Setting write (setting 4 = auto-delete recordings) |
| 12 | Clear data |
| 13 | Reset Wi-Fi |
| **30, 31** | **Delete one recording** (host-sent) |
| 50, 51, 52, 151 | Firmware / OTA |
| 102 | Factory reset |
| 103, 109 | Privacy / active flag |
| **104** | **Delete all recordings** |
| 105 | Unknown. Link drops (power off?) |
| 121, 125, 128 | Wi-Fi config, Find My reset |
| any type 2/3/5 outgoing frame | Bulk/OTA data |

**Our allowlist:** pre-handshake `0xFE10`, `0xFE12` (only after `0xFE11`), then cmds **1, 3, 4, 9, 26, 28, 29**. Nothing else gets written.
Also out of scope: 20–23 (recording control) and 10/16 (Wi-Fi).

---

## 9. What is open for the NotePin

1. **Protocol version.** Read it from the advertisement (bleak bytes 18–19). It decides whether the link is plaintext, RSA (20) or ECDH (30).
2. Advertised name and model bytes. Expect `0x0370` = 880.
3. Is the GATT layout the same (`0x1910`/`0x2BB0`/`0x2BB1`)?
4. Ogg flag in the handshake (`@11`) and segment size in the file header. The NotePin is the same generation as the original Note, so **segment size 80 + bare Opus** is a real possibility.
5. Session-list stride for its protocol version.
6. Whether the bind token is the `user_id` or the JWT `sub`.
