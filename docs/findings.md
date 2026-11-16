# Findings log: NotePin vs Note Pro

What worked, what failed, and how the NotePin differed from the Note Pro docs. Newest entries at the bottom.

## 2026-11-16: Setup
- Cloned the reference repos: plaude-archiver @ e87f345, plaudio @ c5c3594, plaude-hla @ 6861371.
- venv: bleak 3.1.0, cryptography 50.0.2, requests 2.34.2 (Python 3.13.2).
- Wrote `docs/protocol-notes.md`. Main conflicts between the refs:
  - Is a local RSA key accepted? [HLA] says yes, plaudio observed no. Plan: use the cloud `gen_key` pair.
  - Session-list stride for protocol ≥ 7: 10 bytes (observed) vs 8 (HLA decompile).
  - Delete command ID: 30 vs 31. Both are blocked.
- No device contact yet.

## 2026-11-16: Gate 1, scan and GATT dump ✅
Read-only: no writes, no subscriptions. Raw dumps are in `logs/gate1-*.txt` (gitignored, they contain the serial).

**Advertisement.** The pin shows up under two identities at the same time. Both give an identical GATT table, so they are one device:
- `PLAUD NotePin`, manufacturer 0x005D: this is the one to use.
- `Plaud `, Apple manufacturer data 0x004C (`12 02 …`, Find My style). No serial, no protocol version.
- The iOS app must select on 0x005D manufacturer data, not on a name containing "Plaud".

**0x005D payload differs from the Note Pro** (company ID stripped):
```
NotePin : 04 | 56 02 02 02 | 08 | 880003…0469 (8B) | 44 | 14 00 | 04 cd e9 b3 a4 | 01 01
NotePro : 02 | 71 03 | 04 | 56 00 07 01 | 08 | 881…        (8B) | 44 | 14 00 | 04 01 00
```
- The fields are length-prefixed (2, 4, 8). **The NotePin leaves out the 2-byte model block**, so the Note Pro offsets don't apply (serial at 6, not 9; protocol at 15, not 18). The parser now anchors on the serial.
- Serial prefix `880` = NotePin. ✔
- **Protocol version 20, the same as the Note Pro.** That means the RSA unlock + ChaCha20-Poly1305 path, which the refs have proven on hardware. Not plaintext, not ECDH.
- `56 02 02 02` = 'V' plus a 3-byte firmware version (Note Pro: `56 00 07 01`).

**GATT**
| Service | Char | Props | Note Pro docs? |
|---|---|---|---|
| `1910` | `2bb1` | write, **write-without-response** | Same UUID. The docs list write only |
| `1910` | `2bb0` | notify | Same |
| `1910` | `b001` | read, value `01 02`, desc "V1 read characteristic" | **New**, not in any ref |
| `1910` | `b004` | indicate | Listed in [HLA] as "secondary notify". Unused |
| `180f` | `2a19` | read, notify: 90% | Same |
| `1804` | `2a07` | Tx power: 4 | Not documented |
| `87290102-3c51-43b1-a1a9-11b9dc38478b` | `6aa50001…000a` | read | **New.** Appears to be the Apple Find My accessory info service: manufacturer "PLAUD", model "PLAUD NotePin", firmware `0b 03 01 00`, Find My version `00 00 01 00` |

- MTU 247. ✔
- Verdict: the command channel (`1910`/`2bb0`/`2bb1`) matches the Note Pro. Gate 3 can follow the protocol-20 flow unchanged.

## 2026-11-16: Gate 2, keys ✅
Route A from the notes (consumer API, `pld_ut` cookie), run by `scripts/gate2_keys.py`.
- `pld_ut` is an **HttpOnly** cookie, so page JS can't read it. Copied by hand from DevTools into `secrets/pld_ut.txt`.
- JWT: no `typ` claim. `region` = `aws:ap-southeast-1` → `api-apse1.plaud.ai`, with no -302 redirect needed. **The token expires after ~1 day**, which doesn't matter: it's only needed for this one-time fetch.
- `GET /device-app/device/list`: 1 device, and the NotePin serial is on the account. ✔
- `sn-sign`: 256 bytes, fp `c0242939dba4`. Same shape as the Note Pro.
- `gen_key`: RSA-2048. Public and private keys match. Pub fp `5acedc88f295`. Called **once**; the raw reply is backed up in `secrets/gen_key_response.json`.
- Bind token: the JWT `sub` is already 32 chars, so no padding. The [ARC] (user_id) and [PIO] (sub-normalised) rules give the same value. Not yet checked against the in-app bindToken.
- Not yet known: whether this `gen_key` pair is the one the pin stored at bind time. Gate 3 will show it: the `0xFE12` secret either decrypts or it doesn't.
- `secrets/` is 0700, files are 0600, and the folder is gitignored.

## 2026-11-16: Gate 3, unlock + handshake ✅
`scripts/gate3_handshake.py` (shared link code in `scripts/pinlink.py`, with a send-side allowlist). Full packet log: `logs/gate3-20261116-202351.log`.

**Unlock (protocol 20): identical to the Note Pro / [ARC] flow.**
- Sent the 256 B SN signature as 3 × `0xFE10` chunks (100/100/56 B). Waited 3 s between chunks, as [ARC] does.
- The pin **skipped `0xFE11`** and went straight to 3 × `0xFE12` chunks (256 B): "already bound". So our public key never went over the air.
- RSA-PKCS1v15 decrypt with the cloud `gen_key` private key gave 80 B. The `PLAUD.AI` seal opened. ✔ **The `gen_key` pair is the one the pin stored at bind time.**
- Everything after that is ChaCha20-Poly1305. Host seq started at 2, device seq at 1.

**Handshake (cmd 1, mode 0): accepted on the first try.** No cmd-2 serial challenge, so mode 1 was never needed.
```
-> 01 01 00 | 02 00 00 | <32-char bind token = JWT sub>
<- 01 01 00 | 00 | 14 00 | 05 1e | 01 | 01 | 00 | 00 | 56 02 02 02
            status protocol tz+5:30 ch  wifi nsagc OGG  'V' fw 2.2.2
```
- Bind token = JWT `sub` (32 chars, used as-is). ✔ The in-app check isn't needed any more.
- Timezone +05:30 is stored on the pin.
- **Difference from the Note Pro: the `ogg_audio` byte [11] = 0.** The Note Pro sends 1, and plaudio would reject this reply because it requires [11] == 1. Mono (ch = 1). So, as with the original Note, expect **bare 80-byte Opus frames** that we wrap in Ogg ourselves. [ARC] `plaud_ble_pull.py` already handles this (`write_ogg_opus`, frame = 80). Gate 4 will confirm it.
- The 16-byte reply ends with the firmware tag `56 02 02 02`, the same as the advertisement.
- Battery cmd 9 → `01 09 00 00 24` = **36%**. Gate 1 read **90%** from GATT `2a19` about an hour earlier, so one of them is stale or uses a different scale. Re-check both in gate 4.
- The "disconnected" line at the end of the log is our own `close()`, not the pin dropping the link.
- Sent only: FE10 ×3, cmd 1, cmd 9.

## 2026-11-16: Gate 4, list + download + decrypt ✅
`scripts/gate4_pull.py` (decode step in `scripts/plaudfile.py`, which also runs offline). Packet log: `logs/gate4-20261116-204616.log`. Audio is in `recordings/` (gitignored).

**List (cmd 26).** Request `01 1a 00 | u32 now | u32 cursor 0 | u8 0`. Reply `… | u32 req | u16 total=1 | u16 offset=0 | entries`.
- **Stride 10 is confirmed for protocol 20** (HLA's claim of 8 is wrong). Entry = `u32 session | u32 size | 01 00`.
- **The session ID is the recording's Unix start time**: 1794840695 = 2026-11-16 20:21:35 local. So "newest" = the largest ID.
- Only 1 recording was on the pin: 88,832 B.

**Download (cmd 28) `[sid][0][size]`.** Head `01 1c 00 <sid> 00` (status 0).
- 2.5 s for 87 KiB, **~34 KiB/s**. Data frames `02 <sid> <u32 off> <u8 len> data`, contiguous, no gaps.
- End marker `02 <sid> ff ff ff ff a0 01 00…` (code 1, benign), then tail `01 1d 00 <sid> ff ff` (crc field 0xFFFF, so no CRC is given).
- **No sync-stop needed** after a clean transfer.

**File = `PLAUD.AI` v1 encrypted container. This is the main difference from the Note Pro.**
- `header_size 512, file_type 5, channel 1, encrypt_type 1, counter 0, duration_s 0`.
- **`segment_size 80`**, the same as the original Note. The Note Pro uses 0.
- The user-ID field in the header holds the placeholder `userid_0123456789abcdef…`, not the real ID.
- File key = RSA-PKCS1v15 decrypt of header[256:512] with the `gen_key` private key ✔.
- Each 80 B segment is decrypted separately with ChaCha20, **counter reset to 0 for each**. Result: 1104 bare Opus frames, **every TOC byte = 0xB8** (CELT, 20 ms, mono). Wrapped in Ogg ourselves.
- **[ARC]'s `decrypt_plaud_file` would get this wrong**: it decrypts segmented files as one stream.
- Result: 22.08 s Opus, 48 kHz output, mono. ffmpeg full decode has 0 errors. Mean -20.6 dB, peak -0.5 dB, so it's real audio, not silence. An `.m4a` copy is there for easy listening.

**Throughput math for the app:** ~4 KB per second of audio, at ~34 KiB/s. An hour of recording is ~14 MB and takes **~7 min** over BLE on the Mac.

**Battery is still unresolved.** cmd 9 says `0x24` = 36%, while GATT `2a19` still reads `0x5a` = 90% (re-read after gate 4). Check against the Plaud app's display some time. Not important for sync.

Sent across all of gate 4: FE10 ×3, cmd 1, 26, 28. No sync-stop, no delete. **All four gates pass on the NotePin.**
