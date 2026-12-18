import Foundation
import PlaudKit

/// What Claude can do with one recording. Free-form questions are stored separately as "asks".
public enum InsightKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case summary, actions, cleanup

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .summary: return "Summary"
        case .actions: return "Action Items"
        case .cleanup: return "Clean Transcript"
        }
    }
    /// Button label when there is no result yet.
    public var verb: String {
        switch self {
        case .summary: return "Summarize"
        case .actions: return "Find Action Items"
        case .cleanup: return "Clean Up Transcript"
        }
    }
    public var symbol: String {
        switch self {
        case .summary: return "text.alignleft"
        case .actions: return "checklist"
        case .cleanup: return "wand.and.stars"
        }
    }
    /// Cleanup rewrites the whole transcript, so it needs room for long output.
    public var maxTokens: Int { self == .cleanup ? 64000 : 16000 }
}

/// One piece of Claude output, with enough provenance to show where it came from and whether it's stale.
public struct ClaudeResult: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    /// InsightKind raw value, "ask" or "digest".
    public var kind: String
    /// The user's question, for asks.
    public var prompt: String?
    public var text: String
    public var model: String
    /// "Claude Code" or "Anthropic API".
    public var via: String
    public var created: Date
    /// `Transcript.created` of the transcript(s) this was made from; differs once a recording is re-transcribed.
    public var source: Date?
    public var inputTokens: Int?
    public var outputTokens: Int?
    /// Only for API-key runs. Claude Code runs are covered by the user's plan.
    public var costUSD: Double?

    public init(kind: String, prompt: String? = nil, reply: EngineReply, via: String, source: Date?) {
        id = UUID(); self.kind = kind; self.prompt = prompt
        text = reply.text; model = reply.model; self.via = via; created = Date(); self.source = source
        inputTokens = reply.inputTokens; outputTokens = reply.outputTokens; costUSD = reply.costUSD
    }

    public var footnote: String {
        var s = "\(ClaudeModel.title(model)) via \(via) · \(created.formatted(date: .abbreviated, time: .shortened))"
        if let c = costUSD { s += String(format: " · $%.3f", c) }
        return s
    }
}

/// plaud_<session>.insights.json, next to the transcript. Everything here can be regenerated.
public struct Insights: Codable, Equatable, Sendable {
    public var title: String?
    public var excerpt: String?
    /// Transcript the title was made from.
    public var titleSource: Date?
    /// Why there is no title (unsupported language, safety filter…), so we don't retry the same transcript forever.
    public var titleNote: String?
    public var results: [String: ClaudeResult] = [:]
    public var asks: [ClaudeResult] = []
    /// A title the user typed. Never replaced by a generated one.
    public var userTitle: String?
    /// Structured notes (summary, decisions, action items) from Claude.
    public var notes: RecordingNotes?
    /// The chat about this recording, oldest first.
    public var chat: [ChatMessage]?
    /// Language the user picked for this recording ("en"), or nil for the app default.
    public var language: String?

    public init() {}

    enum CodingKeys: String, CodingKey { case title, excerpt, titleSource, titleNote, results, asks, userTitle, notes, chat, language }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        excerpt = try c.decodeIfPresent(String.self, forKey: .excerpt)
        titleSource = try c.decodeIfPresent(Date.self, forKey: .titleSource)
        titleNote = try c.decodeIfPresent(String.self, forKey: .titleNote)
        results = (try? c.decodeIfPresent([String: ClaudeResult].self, forKey: .results)) ?? [:]
        asks = (try? c.decodeIfPresent([ClaudeResult].self, forKey: .asks)) ?? []
        userTitle = try? c.decodeIfPresent(String.self, forKey: .userTitle)
        notes = try? c.decodeIfPresent(RecordingNotes.self, forKey: .notes)
        chat = try? c.decodeIfPresent([ChatMessage].self, forKey: .chat)
        language = try? c.decodeIfPresent(String.self, forKey: .language)
    }

    public func result(_ k: InsightKind) -> ClaudeResult? { results[k.rawValue] }

    public static func url(folder: URL, session: UInt32) -> URL { folder.appendingPathComponent("plaud_\(session).insights.json") }

    public static func load(folder: URL, session: UInt32) -> Insights {
        guard let d = try? Data(contentsOf: url(folder: folder, session: session)),
              let v = try? Coding.decoder.decode(Insights.self, from: d) else { return Insights() }
        return v
    }

    public func save(folder: URL, session: UInt32) throws {
        try Coding.encoder.encode(self).write(to: Self.url(folder: folder, session: session), options: .atomic)
    }
}

/// digests/<yyyy-MM-dd>.json plus a readable .md copy, in the recordings folder.
public struct Digest: Codable, Equatable, Sendable {
    public var day: String
    public var sessions: [UInt32]
    public var result: ClaudeResult

    public init(day: String, sessions: [UInt32], result: ClaudeResult) {
        self.day = day; self.sessions = sessions; self.result = result
    }

    public static func folder(_ root: URL) -> URL { root.appendingPathComponent("digests", isDirectory: true) }
    public static func url(root: URL, day: String) -> URL { folder(root).appendingPathComponent("\(day).json") }

    public static func load(root: URL, day: String) -> Digest? {
        guard let d = try? Data(contentsOf: url(root: root, day: day)) else { return nil }
        return try? Coding.decoder.decode(Digest.self, from: d)
    }

    public func save(root: URL) throws {
        try FileManager.default.createDirectory(at: Self.folder(root), withIntermediateDirectories: true)
        try Coding.encoder.encode(self).write(to: Self.url(root: root, day: day), options: .atomic)
        let md = "# NotePin daily digest, \(Days.title(day))\n\n\(result.text)\n\n---\n\(result.footnote)\n"
        try md.write(to: Self.folder(root).appendingPathComponent("\(day).md"), atomically: true, encoding: .utf8)
    }
}

/// Calendar-day keys in local time ("2026-11-17"). A recording belongs to the day it started.
public enum Days {
    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"; return f
    }()
    public static func key(_ d: Date) -> String { fmt.string(from: d) }
    public static func date(_ key: String) -> Date? { fmt.date(from: key) }
    public static func title(_ key: String) -> String {
        guard let d = date(key) else { return key }
        if Calendar.current.isDateInToday(d) { return "Today" }
        if Calendar.current.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

enum Coding {
    static let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601; return e
    }()
    static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
}

extension RecordingStore.Item {
    public var insights: Insights { Insights.load(folder: folder, session: session) }
    public var dayKey: String { Days.key(started) }
}
