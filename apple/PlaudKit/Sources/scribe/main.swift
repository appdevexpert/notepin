import Foundation
import PlaudKit
import PlaudTranscribe

// scribe: test the on-device transcription stack from the terminal. Shares the model folder with the Mac app.
//
//   scribe models
//   scribe install <model-id>
//   scribe delete <model-id>
//   scribe run <model-id> <recordings-folder> [--lang en] [--force]
//   scribe file <model-id> <audio-file> [--lang en]

let args = CommandLine.arguments
func arg(_ n: String) -> String? { args.firstIndex(of: n).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(2) }
let store = ModelStore(root: ModelStore.defaultRoot())
let lang = arg("--lang")

switch args.count > 1 ? args[1] : "help" {
case "models":
    print("models in \(store.root.path)")
    for m in ModelCatalog.models() {
        let st = store.isInstalled(m.id) ? "installed, \(store.bytes(m.id) / 1_000_000) MB on disk" : "\(m.megabytes) MB download"
        print("  \(m.recommended ? "*" : " ") \(m.title.padding(toLength: 14, withPad: " ", startingAt: 0)) \(m.id)  (\(st))")
    }
case "install":
    guard args.count > 2 else { fail("scribe install <model-id>") }
    let id = args[2]
    let t0 = Date()
    nonisolated(unsafe) var last = -1
    try await store.install(id, downloaded: { f in
        let p = Int(f * 100)
        if p / 10 != last / 10 { print("  download \(p)%"); last = p }
    }, preparing: { print("  preparing (Core ML compile for this chip)…") })
    print("installed \(id) in \(Int(Date().timeIntervalSince(t0))) s, \(store.bytes(id) / 1_000_000) MB")
case "delete":
    guard args.count > 2 else { fail("scribe delete <model-id>") }
    try store.delete(args[2]); print("deleted \(args[2])")
case "file":
    guard args.count > 3 else { fail("scribe file <model-id> <audio>") }
    let t = Transcriber(store: store)
    let tr = try await t.transcribe(URL(fileURLWithPath: args[3]), model: args[2], language: lang)
    print(tr.plainText(started: Date()))
    print("(\(tr.language), \(String(format: "%.1f", tr.processingSeconds)) s)")
case "run":
    guard args.count > 3 else { fail("scribe run <model-id> <recordings-folder>") }
    let rs = try RecordingStore(folder: URL(fileURLWithPath: args[3]))
    let t = Transcriber(store: store)
    for item in rs.items.reversed() where args.contains("--force") || !item.hasTranscript {
        guard let audio = item.transcribableURL else { print("skip \(item.session): no audio"); continue }
        let tr = try await t.transcribe(audio, model: args[2], language: lang)
        try tr.save(folder: item.folder, session: item.session, started: item.started)
        let secs = item.entry.seconds ?? 0
        print("\(item.session): \(tr.segments.count) segments, \(tr.language), \(String(format: "%.1f", tr.processingSeconds)) s for \(String(format: "%.0f", secs)) s audio")
        print("   \(tr.text.prefix(200))")
    }
default:
    print("scribe models | install <id> | delete <id> | file <id> <audio> [--lang xx] | run <id> <folder> [--lang xx] [--force]")
}
