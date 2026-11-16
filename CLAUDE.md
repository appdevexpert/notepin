# Project: Plaud NotePin direct BLE access

## Goal
Build my own iOS app that talks to my Plaud NotePin (original model)
over Bluetooth and pulls recordings straight off the device,
bypassing the Plaud app. I own the device and only want my own audio.

## Why
The Plaud app caps transcription minutes per month and needs me to
open it to sync. I want the raw audio so I can transcribe a full
day of recordings with my own model.

## Scope
- Now: prove on my Mac that the NotePin can be read over BLE.
- Next: port the working protocol to an iOS app (CoreBluetooth in
  Swift, or react-native-ble-plx) with background sync.
- Later: on-device Whisper transcription and fact extraction.
- A Mac app version is a fallback I can build anytime.

## What is known
- The NotePin cannot be mounted over USB. BLE and Wi-Fi only.
- iOS sandboxing blocks reading the Plaud app's files.
- Three open-source projects pull recordings over BLE, but all were
  built on the Plaud Note Pro. The NotePin is untested. That is the
  open question this project answers.
- The device only unlocks with a signature and RSA key issued once
  by Plaud's cloud for my account. After that it works offline.
- Recordings are encrypted on the device and decrypt to Ogg Opus.
- The device does not advertise while the Plaud phone app is
  connected to it.
- Fallback if BLE fails: Plaud's official CLI (@plaud-ai/cli) can
  download audio from the cloud after a normal app sync.

## Do this now, without asking
1. Clone these into ./reference:
   - https://github.com/roopen219/plaude-archiver
   - https://github.com/Nurozen/plaudio
   - https://github.com/hardware-liberation-army/plaude-hla
2. Save this whole brief as CLAUDE.md in the project root.
3. Init git, and add secrets/, .venv/ and *.ogg to .gitignore.
   Commits must come from the appdevexpert GitHub account.
4. Create a Python venv and install bleak, requests, cryptography.
5. Read the protocol docs in all three repos and write
   docs/protocol-notes.md summarising the GATT layout, handshake,
   key acquisition, file listing, transfer and decryption.

## Then work through these gates, stopping to report after each
1. Scan: find my NotePin and dump its GATT services and
   characteristics. Compare with the Note Pro docs.
2. Keys: walk me through getting the device signature and RSA key
   from my Plaud account. Store them in ./secrets.
3. Handshake: attempt the unlock. Log every packet both ways.
4. Pull: list recordings, download the newest, decrypt to .ogg,
   and confirm it plays.

## Rules
- Never send delete, format or firmware commands to the device.
- If a gate fails, stop and show me the raw bytes and your best
  hypothesis before trying anything else.
- Keep a running log in docs/findings.md of what worked and what
  differed from the Note Pro.
- Before gate 1, remind me to: make a 1-minute test recording,
  force-quit the Plaud app on my phone, press the pin's button to
  wake it, and allow Bluetooth for my terminal in macOS settings.
