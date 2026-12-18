# NotePin

A Mac app (and an iPhone app) that copies recordings straight off a
**Plaud NotePin** over Bluetooth, transcribes them on your Mac with Whisper,
and keeps every file. No minute limits, no subscription, nothing uploaded.

Website and signed app: <https://www.notepin.dev>

> NotePin is an independent project. It is not made by, endorsed by, or
> affiliated with Plaud. Plaud and NotePin are trademarks of their owners.

## What is in this repository

| Path | What it is |
|---|---|
| `apple/` | The macOS menu bar app (`NotePinBar`), the iOS app (`NotePinSync`) and `PlaudKit`, the Swift package that talks to the pin |
| `scripts/` | The Python tools used to work out the protocol on a Mac (`gate1`…`gate4`), plus `release.sh` |
| `docs/protocol-notes.md` | How the pin's Bluetooth protocol, unlock and file transfer work |
| `docs/findings.md` | A running log of what was tried on the NotePin and what differed from the Note Pro |
| `docs/design/` | The app's designs (`.fig`, opens in Figma or OpenPencil) |
| `web/` | The notepin.dev website |

## Build it yourself

You need macOS 14 or later, Xcode 16 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
git clone https://github.com/appdevexpert/notepin.git
cd notepin/apple
xcodegen generate
open NotePin.xcodeproj        # run the NotePinBar scheme
```

The Python tools in `scripts/` need Python 3.11 or later:

```sh
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
```

A source build is ad-hoc signed and has no license check, no analytics and no
automatic updates. Your settings for a signed build go in
`apple/Config/Official.xcconfig` (see `Official.xcconfig.example`); that file is
git-ignored.

There is a command-line tool too, `plaudctl` (usage at the top of
`apple/PlaudKit/Sources/plaudctl/main.swift`):

```sh
cd apple/PlaudKit && swift run plaudctl list --keys notepin-keys.json
```

## Your pin's keys

The pin only unlocks with a signature and an RSA key that Plaud's cloud issues
once per account. During setup the app signs in to Plaud's own website in a
web view, reads the session cookie, and fetches those keys. After that it
works offline.

- The keys stay on your device: a file only you can read (mode 0600) in
  Application Support on the Mac, the Keychain on iPhone.
- The Python scripts keep them in `secrets/`, which is git-ignored.
- Never share `secrets/` or `notepin-keys.json`: they unlock your pin.

NotePin only reads from the pin. It never sends delete, format or firmware
commands.

## Security

If you find a security problem, please email satya@notepin.dev rather than
opening a public issue.

## Credits

The protocol work builds on three open projects, all written for the Plaud
Note Pro:

- [roopen219/plaude-archiver](https://github.com/roopen219/plaude-archiver) (MIT)
- [Nurozen/plaudio](https://github.com/Nurozen/plaudio) (MIT)
- [hardware-liberation-army/plaude-hla](https://github.com/hardware-liberation-army/plaude-hla) (protocol documentation)

See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## License

GPL-3.0. See [LICENSE](LICENSE). The signed app on notepin.dev is the same
code, built and notarized for you.
