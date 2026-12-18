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

## 2026-11-16: Sync everything (Python) ✅
- `scripts/sync_all.py`: one connection; lists sessions and pulls every session not already in `recordings/index.json`, oldest first. Each one gets `.bin` (exact bytes) + `.ogg` + an index entry (size, crc32, started, synced_at, ogg or decode_error). `--dry-run` lists only. A failed download sends sync-stop (cmd 29) and waits for the cmd 30 ack. It never deletes anything.
- Tested: "1 on pin, 1 already synced, 0 new". A multi-file run still needs more recordings on the pin.
- `scripts/export_keys.py` → `secrets/notepin-keys.json` (format `notepin-keys/1`: serial, SN signature, bind token, RSA key pair). This is the only thing the apps need. It works offline from now on.

## 2026-11-16: Swift port (PlaudKit + plaudctl + apps) ✅ on Mac
`apple/PlaudKit` is a Swift package with no third-party dependencies: CoreBluetooth, CryptoKit, Security, AudioToolbox.
- Same send-side allowlist as `pinlink.py` (FE10, cmds 1/3/4/9/26/28/29). Delete/format/firmware can't be expressed; there's a unit test for it.
- The bind token is masked in the logs.
- **FE10 ×3 back-to-back with write-with-response and no delay works.** The pin answered 3 × FE12 within 0.6 s, so the Python per-chunk wait isn't needed.
- CoreBluetooth reports max write 512 B (with response). Manufacturer data in CB includes the `5d 00` company prefix.
- **`plaudctl list`**: scan → unlock → handshake → list in 1.9 s.
- **`plaudctl sync` into an empty folder**: 88,832 B in 2.4 s (36.5 KiB/s). `.bin` **byte-identical** to the Python download, `.ogg` **byte-identical** to the Python decoder's output.
- Swift `RecordingStore` reads and writes the same `index.json` as `sync_all.py`. It ran against `recordings/`: "1 already synced, 0 new", index untouched.
- New: a `.caf` copy of each recording. Opus packets go into CAF via AudioFile, so QuickTime/afplay/AVAudioPlayer play it with no Ogg support. Checked by decoding with `afconvert`: 22.08 s, mean -20.6 dB, the same as the Ogg.
- 8 unit tests pass: RFC 8439 ChaCha20, Ogg CRC, zlib CRC, NotePin advert parser, allowlist guard, wire bytes vs gate logs, session cipher + replay, real file vs Python.
- **NotePin Bar** (macOS menu bar app, `apple/project.yml` → XcodeGen):
  - Sync Now, auto-sync every 15 min (quiet "pin not nearby" when out of range), recent recordings, Open/Change folder, Import Keys, live log window.
  - Default folder `~/Documents/NotePin Recordings`. Keys live in `~/Library/Application Support/NotePinSync/notepin-keys.json` (0600). Log in `~/Library/Logs/NotePin/`.
  - Builds and runs, signed with Apple Development (team 34MJDM3T45). First launch is waiting on the macOS Bluetooth permission prompt.
- **NotePin (iOS)**:
  - Import the key bundle via Files → Keychain (`AfterFirstUnlockThisDeviceOnly`), Sync Now with progress, play the CAF, share the `.ogg`. Recordings are visible in the Files app.
  - Background: `bluetooth-central` + state restoration + a pending connect to the pin's peripheral UUID (saved after the first manual sync). A BGAppRefresh re-arm keeps a 20 min cooldown, so the pin (which re-advertises right after a disconnect) doesn't cause a reconnect loop.
  - Compiles for the simulator and device SDKs. **Untested on a real iPhone.**

## 2026-11-16: Battery, resolved
- **cmd 9 is the live value; GATT `2A19` is not.** Reply `01 09 00 <status> <percent>`, the same layout as [HLA]'s `0109000064` = 100%.
- Readings over the day: cmd 9 went 36% (status 0) → 53% → 54% (status 1). GATT `2A19` read **90% every time**, so it looks frozen.
- **Status byte = charging flag.** It read 1 (53%, 54%) while the pin was on its charger (confirmed by the user) and 0 (36%) earlier, off the charger. Only one off-charger sample so far.
- The apps read cmd 9 (and 2A19, for the log only) once per sync, right after the handshake. A failed read never fails the sync. The last value and its time are saved, so the popup / iOS screen shows it while the pin is out of range, with the time of the reading once it's more than 20 min old.

## 2026-11-16: On-device transcription (WhisperKit 1.1.1)
- **Engine:** WhisperKit (Core ML Whisper), in a new `PlaudTranscribe` module inside the PlaudKit package. PlaudKit itself stays free of it.
- **Models are not bundled.** The user downloads one in the app from `argmaxinc/whisperkit-coreml` on Hugging Face and can delete it there. The app offers three multilingual models; WhisperKit's device table filters what each chip runs well:
  | Option | Mac (M1 Pro) | iPhone 16 Pro | Download |
  |---|---|---|---|
  | Best accuracy (recommended) | `large-v3-v20240930_626MB` | `large-v3-v20240930_turbo_632MB` | 627 / 646 MB |
  | Balanced | `small` | `small` | 486 MB |
  | Fast | `base` | `base` | 147 MB |
- **Storage:** each model lives in its own folder (`~/Library/Application Support/NotePinSync/Models/<id>` on Mac, Application Support/Models on iOS, excluded from backup). Deleting a model removes that folder.
  - A model counts as installed only after one successful load writes `ready.json`. That load fetches the tokenizer and compiles the model for the chip. The UI shows this step as "Preparing".
- **Output:** `plaud_<session>.transcript.json` (segments with timings, for fact extraction later) and `plaud_<session>.txt` (readable) sit next to the audio. `index.json` is untouched, so the Python tools still work.
- **Input:** the `.caf` (Opus) decodes natively in AVFoundation, with no conversion step. VAD chunking is on for long recordings. `[BLANK_AUDIO]`-style markers are dropped.
- **First result (Mac, `base`):** the 22 s test recording transcribed in 1.6 s. Language auto-detected as `en`. The small model garbles words ("DirectX", "gate 3's still deleted").
- **Best accuracy (`large-v3-v20240930_626MB`) on the same file:** 2.9 s, word-perfect ("direct access", "Gate 1 and 2 have passed, gate 3 still needed"). The one-time install took 851 s on the M1 Pro, mostly Core ML compiling, and uses 637 MB on disk. This is the right default.
- **Terminal tool:** `apple/PlaudKit/.build/debug/scribe models | install | delete | file | run`. It shares the model folder with the Mac app.

## 2026-11-16: Battery, off charger
- A reading from the phone at 23:57: cmd 9 gave **97%, status 0**, off the charger. That is a second off-charger sample, and it supports status = charging flag.

## 2026-11-17: Summaries and fact extraction, first measurements
- **Setup:** a synthetic hour-long transcript (13.5k tokens: 7 scenes with 14 planted facts, buried in small talk) and the harness in `scripts/llm_eval/`. Tested on the Mac (M1 Pro, macOS 27.0.1). The iPhone runs iOS 27.2, so the same Apple models apply there.
- **Apple on-device model (FoundationModels `SystemLanguageModel`):** context is **4,096 tokens**, about 3,000 words or roughly 20 minutes of speech.
  - One-shot over the hour fails with `exceeds the maximum allowed context size of 4096`.
  - Map-reduce (6 chunks of up to 2.6k tokens) took 151 s to extract and 166 s in total.
  - Per-chunk notes matched **12/14** facts but detached some details. The train was booked for "December 29", but the 29th was this month. Owners were guessed: "Priya: look at the crash", when the speaker said they would look at it.
  - The merge step was worse: **9/14**, with owners invented ("Vikram: cancel gym membership", "Neha: buy a birthday gift") and the summary line "No summary provided."
  - **Verdict:** fine for short, per-recording items (title, a few bullets) with a human glance. Not reliable for whole-day synthesis or "who owes what".
- **Apple Private Cloud Compute (`PrivateCloudComputeLanguageModel`, new in iOS/macOS 27):** reports available, **32,768-token context**, a usage quota (currently below limit), and no per-call price.
  - From an unsigned command-line binary the call fails with `ModelManagerError 1046`. It likely needs a signed app or an entitlement. Not yet measured.
- **Cloud (Claude API):** not run. There is no API key on this Mac.

## 2026-11-17: Titles (on-device) and Claude features

- **Titles:** Apple's on-device model (FoundationModels, macOS/iOS 26) writes a title and one-line excerpt for each transcript. It ran on the 2 real Mac recordings in 1.5 s and 6.0 s, fully offline. Long transcripts are chunked to fit the 4096-token context. Results go in `plaud_<s>.insights.json` next to the audio. Existing recordings are backfilled at launch.
- **Claude, optional and off by default:** Summary, Action Items, Clean Transcript, Ask, and Daily Digest. There are two ways to connect:
  - Claude Code on the Mac (the user's Claude plan). This is the Mac app only.
  - The user's own Anthropic API key, stored in the Keychain. This works on Mac and iPhone.
  - Only transcript text is sent, never audio.
- **Claude Code isolation:** `claude -p` runs in an empty temp dir with `--tools "" --setting-sources "" --settings {"disableAllHooks":true} --strict-mcp-config --disable-slash-commands --no-session-persistence`, plus our own system prompt.
  - `--bare` can't be used. It skips the OAuth login, so it wouldn't use the plan.
  - Without `disableAllHooks`, built-in plugin SessionStart hooks still ran.
- **Real test:** a Sonnet 5.5 summary of the 18 s gate-3 test recording through Claude Code. Took 4.0 s, in 1137 / out 217 tokens. Accurate, and it flagged "open Mac" as a likely recognition error.
- **API-key path:** written (streaming, server-side fallbacks on Opus/Sonnet) but not yet tested with a real key.
- **Policy:** using the subscription through Claude Code is fine for personal use. Anthropic doesn't allow third-party products to offer claude.ai login or plan limits to other users without approval, so a distributed build should ship API-key only, or get approval first.

## 2026-11-17: "Timed out: recording list" means the pin is recording

- **Symptom:** while the NotePin records, unlock, handshake and battery (cmd 9) still answer normally. The list request (cmd 26) gets no reply at all, so every sync timed out from 11:02 to 11:32 and again from 11:45.
- **Record stop notification:** the pin sent this unasked, while connected: `01 17 00 66 e6 fb 6a 01 01 40 56 75 00`.
  - It is cmd 23, record stop: `<session u32> <reason u8> <01> <size u32>`.
  - It matches plaudio's Note Pro layout. Session 1794893414 (11:00:14), 7,689,792 B.
  - The first list sent right after the stop still went unanswered. One sent about a minute later worked.
- **Cmd 3 (get state) on the NotePin, read-only, while recording:** `01 03 00 03 10 00 00 01 04 00 01 8c ef fb 6a 01 00 01`.
  - State 0x1003 means recording. The session (1794895756, a recording started 11:39:16) is at offset 11.
  - Same layout as plaudio's Note Pro, plus 3 trailing bytes.
- **Fix:**
  - Sync now asks for state before listing.
  - If the pin is recording, the iPhone (and a manual or app-open sync on the Mac) stays connected for up to 4 h. It lists 2 s after the cmd 23 stop, retrying once. The Mac's 15-minute timer just notes "recording" and lets go, so it doesn't hide the pin from the iPhone.
  - Record notifications (cmds 20–23) are tracked separately from request replies.
  - iOS background tasks now end themselves when iOS expires them.
- **Hint changed:** removed the "wake it (button)" advice. The pin advertises without it, and a press can start a recording.
- **Verified:** the Mac's launch sync detected recording via cmd 3 in about 2 s and disconnected without sending a list. The wait-then-sync path on the iPhone still needs a real stop to confirm.

## 2026-11-17: Wi-Fi transfer, groundwork (nothing sent to the pin)

- **Handshake flag:** the NotePin's handshake reply has the Wi-Fi flag set at byte 9, the same as the Note Pro (`01 01 00 00 14 00 05 1e 01 01 00 00 56 02 02 02`). Plaud's hardware comparison page also lists the original NotePin with 2.4 GHz Wi-Fi.
- **Plaud's "Fast Transfer":** per its support docs, the feature switches a large transfer from Bluetooth to Wi-Fi. The phone and pin must be on the same network, which suggests the pin joins the phone's Wi-Fi rather than hosting its own access point.
- **The references disagree on the command numbers:**
  - "Open Wi-Fi": plaude-archiver says cmd 16, plaudio says cmd 10.
  - cmd 103: plaude-hla says "WiFi switch", plaudio says "privacy set" and puts it on its never-send list.
  - No one has traced the Wi-Fi transfer protocol itself (the SDK's `IWifiAgent`).
  - So **no Wi-Fi command gets sent until it has been seen in a capture of the Plaud app or confirmed in the NotePin firmware.**

## 2026-12-15: in-app key fetch and launch setup
- Keys can be fetched inside the Mac app: a WKWebView signs in to web.plaud.ai and reads the `pld_ut` cookie; the app then calls device/list, sn-sign and e2ee/gen_key (Fernet-encrypted replies) and adopts the bundle. NotePin serials start with 880. No Python step is needed any more.
- Re-syncs after the key is adopted list 19 files on the pin and skip all already copied (list command `01 1a 00`, unchanged from the Note Pro).
- Trash in the app only moves the local copy to the macOS Trash and marks it deleted so it is not copied again. Nothing is ever sent to the pin.
- Licensing: Polar org "notepin" (license key benefit, 1 activation). Release builds require a key; source builds do not.

### 2026-12-15 — license and update flows verified
- Bought the product through Polar with the 100%-off test code. Polar issued a NOTEPIN key, limited to one Mac.
- Pasting the key into the Release app (Paste → Activate) unlocked it. Polar recorded the activation, and the license survived a relaunch.
- A second activation of the same key is refused by Polar with 403 "activation limit already reached". The app maps that to "This key is already used on another Mac."
- In-app update tested from a local feed: 1.0 found 1.0.1, verified its EdDSA signature, installed it and relaunched.
  - The first attempts failed because Sparkle's helpers were only ad-hoc signed. A post-build step now signs them with the Developer ID.
  - The bundle version was hard-coded at 1.0. It now follows MARKETING_VERSION and CURRENT_PROJECT_VERSION.
- Second-Mac refusal tested in the app: a copy with a separate bundle ID and no saved license tried the same key. It got Polar's 403 and showed the "This license is on another Mac" screen, as designed.
- Keychain note: a license item written by the `security` tool gets an ACL that makes NotePin prompt for the login password. Let the app write the item itself.
- 18:09: the installed Release build (licensed) synced on its own 15-minute timer. Steps: scan, connect, unlock (seal ok), handshake (protocol 20), battery 66%, list.
  - Result: "11 on pin, 11 already synced, 0 new". Earlier the pin listed 19. NotePin never sends delete commands, so the pin or the Plaud app must have removed the other recordings.
  - Nothing was lost. At 17:02 the pin listed 19 recordings and all 19 were already on the Mac. The Mac folder holds 23 .ogg files, so the 8 recordings that left the pin are still on the Mac.

## 2026-12-18 — first notarized release
- First notarization was rejected: Xcode injected `com.apple.security.get-task-allow` into the Release build. Fixed with `CODE_SIGN_INJECT_BASE_ENTITLEMENTS: NO` for Release; `scripts/release.sh` now refuses to submit a build that has it.
- 1.0 (build 1) notarized (Accepted), stapled; Gatekeeper: "Notarized Developer ID". Appcast + update zip live on notepin-web-chi.vercel.app.
- DMG attached to the Polar product as a File Downloads benefit, next to the license key.

## 2026-12-18 — Plaud sign-in and key download (dry run)

- Plaud's "Continue with Google" opens a pop-up. The embedded WKWebView dropped it
  (no WKUIDelegate), so the button did nothing. Fixed: the sign-in view now hosts
  pop-ups in a small window (`createWebViewWith`, `webViewDidClose`) and allows
  script-opened windows. Not yet in a release; installed 1.0 still has the bug.
- Signed in with Google in a Debug build run with `-debugDryRunKeys YES`. Plaud's
  cloud returned the same device keys as the ones saved at gate 2:
  serial, public key, private key, signature and bind token all match.
  So `gen_key` does return the same pair on a repeat call, and signing in again
  is safe for existing users. Nothing was saved or replaced (dry run).
- Released 1.0.1 (build 2) with the sign-in fix: notarized and stapled, published to
  both update feeds. The installed 1.0 found it through Check for Updates and updated
  itself in place. It relaunched as 1.0.1, still licensed, with no keychain prompt.
  On Polar, the download benefit now serves NotePin-1.0.1.dmg; 1.0 is turned off, not deleted.
- Final purchase test after Polar approved the account (live checkout link, $0 with
  NPTEST100, no card asked for). The confirmation page granted a NotePin license key
  and offered NotePin-1.0.1.dmg. The key validates with Polar: granted, 1 activation
  allowed, 0 used, no expiry. NPTEST100 now has 2 of 5 uses spent.
