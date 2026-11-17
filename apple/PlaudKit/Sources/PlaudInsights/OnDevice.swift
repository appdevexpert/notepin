import Foundation
import PlaudKit
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Titles and one-line excerpts from Apple's on-device model (Apple Intelligence). Free, offline, private.
/// The model's context is 4,096 tokens, so long transcripts are gisted in parts and titled from the gists.
public enum OnDevice {
    public enum State: Equatable, Sendable {
        case available
        case notEnabled      // Apple Intelligence is off in Settings
        case notReady        // still downloading the model
        case notEligible     // hardware can't run it
        case unsupportedOS   // older than iOS/macOS 26
        case unavailable(String)

        public var message: String {
            switch self {
            case .available: return "Apple Intelligence is ready on this device."
            case .notEnabled: return "Turn on Apple Intelligence in Settings to get automatic titles."
            case .notReady: return "Apple Intelligence is still getting ready (model downloading). Titles start once it's done."
            case .notEligible: return "This device can't run Apple's on-device model."
            case .unsupportedOS: return "Needs iOS 26 or macOS 26 or later."
            case .unavailable(let s): return "Apple's on-device model is unavailable: \(s)"
            }
        }
    }

    public struct Gist: Sendable { public var title: String; public var excerpt: String }

    public enum Failure: LocalizedError {
        case unavailable(State), language, guardrail, other(String)
        public var errorDescription: String? {
            switch self {
            case .unavailable(let s): return s.message
            case .language: return "No title: this language isn't supported by Apple's on-device model."
            case .guardrail: return "No title: Apple's on-device safety filter declined this transcript."
            case .other(let s): return "No title: \(s)"
            }
        }
        /// Worth retrying later (as opposed to a property of this transcript).
        public var transient: Bool { if case .unavailable = self { return true }; if case .other = self { return true }; return false }
    }

    public static var state: State {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return .available
            case .unavailable(.appleIntelligenceNotEnabled): return .notEnabled
            case .unavailable(.modelNotReady): return .notReady
            case .unavailable(.deviceNotEligible): return .notEligible
            case .unavailable(let r): return .unavailable("\(r)")
            }
        }
        #endif
        return .unsupportedOS
    }

    public static func gist(_ t: PlaudKit.Transcript) async throws -> Gist {
        if t.isEmpty { return Gist(title: "No speech", excerpt: "Nothing intelligible was recorded.") }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            guard case .available = state else { throw Failure.unavailable(state) }
            do { return try await Titler().gist(t) }
            catch let e as LanguageModelSession.GenerationError {
                switch e {
                case .unsupportedLanguageOrLocale: throw Failure.language
                case .guardrailViolation, .refusal: throw Failure.guardrail
                default: throw Failure.other("\(e)")
                }
            }
        }
        #endif
        throw Failure.unavailable(.unsupportedOS)
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, macOS 26.0, *)
@Generable
struct GistOut {
    @Guide(description: "Title naming the main topic, 3 to 7 words, sentence case, no quotes or trailing period. Like a calendar event name.")
    var title: String
    @Guide(description: "One sentence, under 25 words, on what was discussed or decided.")
    var excerpt: String
}

@available(iOS 26.0, macOS 26.0, *)
struct Titler {
    let model = SystemLanguageModel.default
    /// Transcript tokens per call, leaving room for instructions and output in the 4,096-token window.
    let budget = 2600
    let maxParts = 8

    static let instructions = """
    You title transcripts of someone's voice recordings. Transcripts have recognition errors and small talk. \
    Name the main topic the way a calendar event would, for example "Quarterly budget review" or \
    "Call with the plumber about the leak". Use only what is in the transcript. If it is only background \
    noise or small talk, say so in the title.
    """

    func gist(_ t: PlaudKit.Transcript) async throws -> OnDevice.Gist {
        let text = t.segments.map(\.text).filter { !$0.isEmpty }.joined(separator: " ")
        let total = await tokens(text)
        if total <= budget { return try await ask("Transcript:\n\(text)") }

        // Split on segment boundaries into parts of about `budget` tokens, keep at most `maxParts` spread across
        // the recording, gist each, then title the whole from the part gists.
        let charsPerToken = max(1.5, Double(text.count) / Double(max(total, 1)))
        let partChars = Int(Double(budget) * charsPerToken * 0.9)
        var parts: [String] = [], cur = ""
        for s in t.segments where !s.text.isEmpty {
            if cur.count + s.text.count > partChars, !cur.isEmpty { parts.append(cur); cur = "" }
            cur += (cur.isEmpty ? "" : " ") + s.text
        }
        if !cur.isEmpty { parts.append(cur) }
        if parts.count > maxParts {
            let step = Double(parts.count) / Double(maxParts)
            parts = (0..<maxParts).map { parts[Int(Double($0) * step)] }
        }
        var notes: [String] = []
        for (i, p) in parts.enumerated() {
            try Task.checkCancellation()
            if let g = try? await ask("Part \(i + 1) of \(parts.count) of one long recording:\n\(p)") { notes.append("- \(g.title): \(g.excerpt)") }
        }
        guard !notes.isEmpty else { return try await ask("Transcript (start only):\n\(String(parts[0].prefix(partChars)))") }
        return try await ask("Notes on consecutive parts of one long recording:\n\(notes.joined(separator: "\n"))\n\nTitle the whole recording.")
    }

    private func ask(_ prompt: String) async throws -> OnDevice.Gist {
        let s = LanguageModelSession(model: model, instructions: Self.instructions)
        let r = try await s.respond(to: prompt, generating: GistOut.self)
        let title = r.content.title.trimmingCharacters(in: CharacterSet(charactersIn: " .\"'\n"))
        return OnDevice.Gist(title: title, excerpt: r.content.excerpt.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func tokens(_ s: String) async -> Int {
        if #available(iOS 26.4, macOS 26.4, *), let n = try? await model.tokenCount(for: s) { return n }
        return s.count / 3
    }
}
#endif
