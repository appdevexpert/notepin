import Foundation
import PlaudInsights
import PlaudKit

// Developer tool for the insights layer.
//   insight status
//   insight title  <folder> [session|all]         on-device title + excerpt, printed (and saved with --save)
//   insight claude <folder> <session> <summary|actions|cleanup> [model]   via your own Claude Code
//   insight demo   [model]                        Claude Code on a synthetic transcript (no real data sent)

let args = Array(CommandLine.arguments.dropFirst())
func die(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }

func items(_ folder: String) -> [RecordingStore.Item] {
    guard let store = try? RecordingStore(folder: URL(fileURLWithPath: folder, isDirectory: true)) else { die("can't open \(folder)") }
    return store.items.filter { $0.hasTranscript }
}

func runCLI(_ req: EngineRequest) async throws {
    guard let exe = ClaudeCodeCLI.locate() else { die("Claude Code not found") }
    let t0 = Date()
    var shown = 0
    let lock = NSLock()
    let reply = try await ClaudeCodeCLI(executable: exe).run(req) { text in
        lock.lock(); defer { lock.unlock() }
        let new = text.dropFirst(shown); shown = text.count
        FileHandle.standardOutput.write(Data(new.utf8))
    }
    print("\n\n--- \(reply.model) · in \(reply.inputTokens ?? -1) / out \(reply.outputTokens ?? -1) tok · \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
}

switch args.first {
case "status":
    print("on-device:", OnDevice.state.message)
    if let exe = ClaudeCodeCLI.locate() {
        let st = await ClaudeCodeCLI.status(exe)
        print("claude code:", st.path, st.version ?? "?", st.loggedIn ? "signed in (\(st.authMethod ?? "?"))" : "NOT signed in")
    } else { print("claude code: not found") }

case "title":
    guard args.count >= 2 else { die("insight title <folder> [session|all] [--save]") }
    let save = args.contains("--save")
    let which = args.count >= 3 && args[2] != "--save" ? args[2] : "all"
    for item in items(args[1]) where which == "all" || String(item.session) == which {
        guard let t = item.transcript else { continue }
        let t0 = Date()
        do {
            let g = try await OnDevice.gist(t)
            print("\(item.session)  \(item.started.formatted())  \(String(format: "%.1f", Date().timeIntervalSince(t0))) s\n  \(g.title)\n  \(g.excerpt)")
            if save {
                var ins = item.insights
                ins.title = g.title; ins.excerpt = g.excerpt; ins.titleSource = t.created; ins.titleNote = nil
                try ins.save(folder: item.folder, session: item.session)
            }
        } catch { print("\(item.session): \(error.localizedDescription)") }
    }

case "claude":
    guard args.count >= 4, let kind = InsightKind(rawValue: args[3]) else { die("insight claude <folder> <session> <summary|actions|cleanup> [model]") }
    guard let item = items(args[1]).first(where: { String($0.session) == args[2] }), let t = item.transcript else { die("no transcript") }
    let model = args.count >= 5 ? args[4] : ClaudeModel.defaultID
    try await runCLI(EngineRequest(system: Prompts.system, user: Prompts.user(kind, item, t), model: model, maxTokens: kind.maxTokens))

case "demo":
    let model = args.count >= 2 ? args[1] : "claude-haiku-5-5"
    let segs = [
        (0.0, "Okay so quick sync on the kitchen renovation."),
        (6.0, "The contractor, Ravi, said the cabinets arrive next Thursday, the 26th."),
        (14.0, "Um, he needs the deposit of forty two thousand rupees by Monday."),
        (22.0, "I'll transfer it tomorrow morning. And can you call the electrician about the extra socket?"),
        (31.0, "Yeah I'll call him tonight. Also the paint color, we said sage green, right?"),
        (38.0, "Right, sage green for the walls, white for the ceiling. Okay that's it."),
    ].map { Transcript.Segment(start: $0.0, end: $0.0 + 6, text: $0.1) }
    let t = Transcript(model: "demo", language: "en", processingSeconds: 0, segments: segs)
    let entry = try JSONDecoder().decode(RecordingStore.Entry.self, from: Data(#"{"size":0,"crc32":"0","started":"","synced_at":"","seconds":44}"#.utf8))
    let item = RecordingStore.Item(session: UInt32(Date().timeIntervalSince1970), entry: entry, folder: URL(fileURLWithPath: "/tmp"))
    print("on-device:", (try? await OnDevice.gist(t)).map { "\($0.title) — \($0.excerpt)" } ?? OnDevice.state.message, "\n")
    try await runCLI(EngineRequest(system: Prompts.system, user: Prompts.user(.summary, item, t), model: model, maxTokens: 4000))

default:
    die("usage: insight status | title <folder> [session|all] [--save] | claude <folder> <session> <kind> [model] | demo [model]")
}
