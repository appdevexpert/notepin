import Foundation
import PlaudKit

/// Structured notes for one recording: a short summary, decisions and action items, each tied to the moment
/// in the recording it came from (`at`, seconds from the start), so the app can play that moment.
public struct RecordingNotes: Codable, Equatable, Sendable {
    public struct Point: Codable, Equatable, Sendable, Identifiable, Hashable {
        public var id: UUID
        public var text: String
        public var at: Double?
        public var done: Bool

        public init(text: String, at: Double?, done: Bool = false) {
            id = UUID(); self.text = text; self.at = at; self.done = done
        }

        enum CodingKeys: String, CodingKey { case id, text, at, done }
        public init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
            text = try c.decode(String.self, forKey: .text)
            at = try? c.decodeIfPresent(Double.self, forKey: .at)
            done = (try? c.decodeIfPresent(Bool.self, forKey: .done)) ?? false
        }
    }

    public var summary: String
    public var decisions: [Point]
    public var actions: [Point]
    public var model: String
    public var via: String
    public var created: Date
    /// `Transcript.created` this was written from.
    public var source: Date?

    public var isEmpty: Bool { summary.isEmpty && decisions.isEmpty && actions.isEmpty }
}

/// One turn of the chat about a recording.
public struct ChatMessage: Codable, Equatable, Sendable, Identifiable {
    public enum Role: String, Codable, Sendable { case user, assistant }
    public var id: UUID
    public var role: Role
    public var text: String
    public var created: Date
    /// The answer was stopped before it finished.
    public var stopped: Bool?

    public init(role: Role, text: String, stopped: Bool? = nil) {
        id = UUID(); self.role = role; self.text = text; created = Date(); self.stopped = stopped
    }
}

/// A structured daily digest: a short paragraph, to-dos and things worth keeping, each linked to a recording moment.
public struct DigestNotes: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable, Hashable {
        public var text: String
        public var detail: String?
        public var session: UInt32?
        public var at: Double?
    }
    public var brief: String
    public var todo: [Item]
    public var keep: [Item]
}

extension Insights {
    /// The title shown everywhere: one the user typed wins over the generated one.
    public var displayTitle: String? { userTitle ?? title }
}

/// Pulls the first JSON object out of a model reply (models sometimes wrap it in ```json fences or add a line).
public enum JSONReply {
    public static func object(_ text: String) -> Data? {
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b else { return nil }
        return String(text[a...b]).data(using: .utf8)
    }

    /// "12:04" or "1:02:04" or a number → seconds.
    public static func seconds(_ v: Any?) -> Double? {
        if let n = v as? Double { return n }
        if let n = v as? Int { return Double(n) }
        guard let s = (v as? String)?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        let parts = s.split(separator: ":").compactMap { Double($0) }
        guard !parts.isEmpty else { return nil }
        return parts.reduce(0) { $0 * 60 + $1 }
    }

    public static func notes(_ reply: String, model: String, via: String, source: Date?) -> RecordingNotes? {
        guard let d = object(reply), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        func points(_ k: String) -> [RecordingNotes.Point] {
            ((j[k] as? [Any]) ?? []).compactMap { e in
                if let o = e as? [String: Any], let t = o["text"] as? String, !t.isEmpty {
                    return RecordingNotes.Point(text: t, at: seconds(o["at"]))
                }
                if let t = e as? String, !t.isEmpty { return RecordingNotes.Point(text: t, at: nil) }
                return nil
            }
        }
        return RecordingNotes(summary: (j["summary"] as? String) ?? "", decisions: points("decisions"), actions: points("actions"),
                              model: model, via: via, created: Date(), source: source)
    }

    public static func digest(_ reply: String) -> DigestNotes? {
        guard let d = object(reply), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        func items(_ k: String) -> [DigestNotes.Item] {
            ((j[k] as? [Any]) ?? []).compactMap { e in
                guard let o = e as? [String: Any], let t = o["text"] as? String, !t.isEmpty else { return nil }
                let s: UInt32? = (o["recording"] as? Int).map(UInt32.init) ?? (o["recording"] as? String).flatMap { UInt32($0) }
                return DigestNotes.Item(text: t, detail: o["from"] as? String, session: s, at: seconds(o["at"]))
            }
        }
        guard let brief = j["brief"] as? String else { return nil }
        return DigestNotes(brief: brief, todo: items("todo"), keep: items("keep"))
    }
}

extension Prompts {
    /// Recording notes as JSON, every point tied to a timestamp from the transcript.
    public static func notes(_ item: RecordingStore.Item, _ t: Transcript) -> String {
        """
        Bracketed timestamps are offsets from the start of the recording.

        \(recording(item, t))

        Write short notes for this recording as one JSON object, and nothing else:
        {"summary": "...", "decisions": [{"text": "...", "at": "m:ss"}], "actions": [{"text": "...", "at": "m:ss"}]}

        - summary: at most 2 short sentences (under 40 words) on what was said and agreed, addressed to the user as "you". No caveats about the transcript.
        - decisions: things that were decided or agreed. Short phrases, at most 6.
        - actions: each distinct task or promise once, phrased as a to-do ("Send Dana the numbers by Friday"). At most 8.
        - "at" is the timestamp of the line where it was said, copied from the transcript.
        Use empty lists when there is nothing. If the recording is only noise or small talk, say so in summary.
        """
    }

    /// A chat turn about one recording. Earlier turns come first so follow-ups make sense.
    public static func chat(_ history: [ChatMessage], _ item: RecordingStore.Item, _ t: Transcript) -> String {
        let past = history.dropLast().map { "\($0.role == .user ? "User" : "You"): \($0.text)" }.joined(separator: "\n\n")
        let q = history.last?.text ?? ""
        return """
        Bracketed timestamps are offsets from the start of the recording.

        \(recording(item, t))

        \(past.isEmpty ? "" : "<conversation_so_far>\n\(past)\n</conversation_so_far>\n\n")Answer the user's question about this recording: \(q)

        Answer briefly and plainly, from the transcript only. After each fact, add the timestamp it came from in \
        square brackets, like [12:04]. If the recording doesn't say, reply that it isn't in the recording and \
        mention the closest related thing if there is one. Use short bullets only for lists.
        """
    }

    /// The day as JSON: a brief, to-dos and things worth keeping, each tied to a recording and moment.
    public static func digestJSON(day: String, _ recs: [(RecordingStore.Item, Transcript, String?)]) -> String {
        let all = recs.map { r in
            recording(r.0, r.1, title: r.2).replacingOccurrences(of: "<recording ", with: "<recording id=\"\(r.0.session)\" ")
        }.joined(separator: "\n\n")
        return """
        These are all of the user's recordings from \(Days.title(day)) (\(day)), in order. Bracketed timestamps \
        are offsets within each recording.

        \(all)

        Write the day as one JSON object, and nothing else:
        {"brief": "...", "todo": [{"text": "...", "from": "recording title", "recording": id, "at": "m:ss"}], "keep": [{"text": "...", "recording": id, "at": "m:ss"}]}

        - brief: 2–3 plain sentences about the day, addressed to the user as "you".
        - todo: each distinct task or promise once, phrased as a to-do. At most 10.
        - keep: facts worth remembering later (prices, names, dates, numbers). At most 8.
        - "recording" is the id attribute of the recording it came from, "at" the timestamp of that line.
        """
    }
}
