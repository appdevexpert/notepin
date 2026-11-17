import Foundation
import PlaudKit

// plaudctl: terminal front end to PlaudKit, used to test the Swift stack against the real pin.
//
//   plaudctl list   --keys <notepin-keys.json>
//   plaudctl sync   --keys <notepin-keys.json> --out <folder> [--verbose]
//   plaudctl decode --keys <notepin-keys.json> <file.bin> <out.ogg>
//   plaudctl import-keys <notepin-keys.json>      (stores them for the menu bar app)

func arg(_ name: String) -> String? {
    let a = CommandLine.arguments
    guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
    return a[i + 1]
}

func fail(_ s: String) -> Never {
    FileHandle.standardError.write(Data((s + "\n").utf8))
    exit(2)
}

func loadKeys() -> KeyBundle {
    guard let path = arg("--keys") else { fail("missing --keys <notepin-keys.json>") }
    do { return try KeyBundle.load(Data(contentsOf: URL(fileURLWithPath: path))) } catch { fail("keys: \(error)") }
}

let args = CommandLine.arguments
let cmd = args.count > 1 ? args[1] : "help"

switch cmd {
case "import-keys":
    guard args.count > 2 else { fail("usage: plaudctl import-keys <notepin-keys.json>") }
    do {
        let b = try KeyBundle.load(Data(contentsOf: URL(fileURLWithPath: args[2])))
        try KeyStore.save(b)
        print("stored keys for NotePin \(b.maskedSerial)")
    } catch { fail("\(error)") }

case "decode":
    let keys = loadKeys()
    let rest = args.drop(while: { $0 != "decode" }).dropFirst().filter { !$0.hasPrefix("--") && $0 != arg("--keys") }
    guard rest.count == 2 else { fail("usage: plaudctl decode --keys k.json in.bin out.ogg") }
    do {
        let r = try PlaudFile.decode(Data(contentsOf: URL(fileURLWithPath: rest[rest.startIndex])), privateKey: keys.privateKey())
        try r.ogg.write(to: URL(fileURLWithPath: rest[rest.startIndex + 1]))
        print("header: \(r.header.map(\.description) ?? "none")  frames \(r.frames)  \(r.seconds) s  -> \(rest[rest.startIndex + 1])")
        if !r.frameData.isEmpty {
            let caf = URL(fileURLWithPath: rest[rest.startIndex + 1]).deletingPathExtension().appendingPathExtension("caf")
            try OpusCAF.write(frames: r.frameData, to: caf)
            print("caf: \(caf.path)")
        }
    } catch { fail("\(error)") }

case "state":
    // Read-only: unlock, then ask the pin whether it is recording (cmd 3).
    let link = PinLink(keys: loadKeys())
    do {
        try await link.open()
        let st = try await link.state()
        print("\(st)\nraw \(st.raw.map { String(format: "%02x", $0) }.joined(separator: " "))")
        await link.disconnect()
    } catch { fail("FAILED: \(error)") }

case "list", "sync":
    let keys = loadKeys()
    let link = PinLink(keys: keys)
    link.verbose = args.contains("--verbose")
    do {
        if cmd == "list" {
            try await link.open()
            if let b = try? await link.battery() {
                print("battery: \(b.percent)% (pin cmd 9)  ·  GATT 2A19 says \(b.gattPercent.map { "\($0)%" } ?? "n/a")")
            }
            let recs = try await link.listRecordings()
            print("\(recs.count) recording(s):")
            for r in recs { print("  \(r.session)  \(r.started)  \(r.size) B  ~\(Int(r.approxSeconds)) s") }
            await link.disconnect()
        } else {
            guard let out = arg("--out") else { fail("missing --out <folder>") }
            let store = try RecordingStore(folder: URL(fileURLWithPath: out))
            let engine = SyncEngine(link: link, store: store)
            var last = ""
            let saved = try await engine.run(phase: { p in
                let s = "\(p)"
                if s != last, !s.hasPrefix("Downloading") || s.hasSuffix("0%") { print("   [\(s)]"); last = s }
            })
            for i in saved {
                print("saved \(i.session): \(i.entry.ogg ?? "-") \(i.entry.caf ?? "-") \(i.entry.seconds.map { String(format: "%.1f s", $0) } ?? "") \(i.entry.decodeError ?? "")")
            }
        }
    } catch {
        fail("FAILED: \(error)")
    }

default:
    print("""
    plaudctl list   --keys k.json
    plaudctl state  --keys k.json      (is the pin recording?)
    plaudctl sync   --keys k.json --out <folder> [--verbose]
    plaudctl decode --keys k.json in.bin out.ogg
    plaudctl import-keys k.json
    """)
}
