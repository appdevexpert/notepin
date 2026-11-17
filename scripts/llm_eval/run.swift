import FoundationModels
import Foundation

let day = try! String(contentsOfFile: "day.txt", encoding: .utf8)
let instr = """
You process transcripts of the user's own voice recordings. Write a short summary of the day, then a bullet list of \
every concrete fact: action items with owner, dates and times, money amounts, names, and decisions. Keep exact numbers and dates. \
Ignore small talk. Do not invent anything.
"""
func now() -> Double { Date().timeIntervalSince1970 }

func oneShot(_ name: String, _ model: some LanguageModel) async {
    let t = now()
    do {
        let s = LanguageModelSession(model: model, instructions: instr)
        let r = try await s.respond(to: "Transcript:\n\(day)")
        try! r.content.write(toFile: "out_\(name).txt", atomically: true, encoding: .utf8)
        print("\(name): ok in \(String(format: "%.1f", now()-t)) s")
    } catch { print("\(name): FAILED after \(String(format: "%.1f", now()-t)) s: \(error)") }
}

// Map-reduce for the 4K on-device model: split on paragraphs into chunks that fit, extract, then merge.
func mapReduce() async {
    let m = SystemLanguageModel.default
    let t = now()
    var chunks: [String] = []; var cur = ""
    for para in day.components(separatedBy: "\n\n") {
        for sentence in para.components(separatedBy: ". ") {
            let cand = cur.isEmpty ? sentence : cur + ". " + sentence
            if (try? await m.tokenCount(for: cand)) ?? 0 > 2600 { chunks.append(cur); cur = sentence } else { cur = cand }
        }
    }
    if !cur.isEmpty { chunks.append(cur) }
    var notes: [String] = []
    for (i, c) in chunks.enumerated() {
        do {
            let s = LanguageModelSession(model: m, instructions: "Extract every concrete fact from this transcript part as short bullets: action items with owner, dates, times, money, names, decisions. Keep exact numbers. Skip small talk. If none, reply NONE.")
            let r = try await s.respond(to: c)
            notes.append(r.content)
        } catch { notes.append(""); print("  chunk \(i) failed: \(error)") }
    }
    let mapTime = now() - t
    let merged = notes.joined(separator: "\n")
    try! merged.write(toFile: "out_ondevice_mapnotes.txt", atomically: true, encoding: .utf8)
    do {
        let s = LanguageModelSession(model: m, instructions: instr)
        let r = try await s.respond(to: "Notes extracted from the day's recordings:\n\(merged)")
        try! r.content.write(toFile: "out_ondevice_mapreduce.txt", atomically: true, encoding: .utf8)
        print("ondevice map-reduce: \(chunks.count) chunks, map \(String(format: "%.1f", mapTime)) s, total \(String(format: "%.1f", now()-t)) s")
    } catch { print("ondevice reduce FAILED: \(error)") }
}

let which = CommandLine.arguments.dropFirst().first ?? "all"
print("day tokens (on-device tokenizer):", (try? await SystemLanguageModel.default.tokenCount(for: day)) ?? -1)
if which == "all" || which == "ondevice1" { await oneShot("ondevice_oneshot", SystemLanguageModel.default) }
if which == "all" || which == "mr" { await mapReduce() }
if which == "all" || which == "pcc" { await oneShot("pcc_oneshot", PrivateCloudComputeLanguageModel()) }
