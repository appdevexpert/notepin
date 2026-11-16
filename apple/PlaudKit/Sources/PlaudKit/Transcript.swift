import Foundation

/// A transcript saved next to its recording:
///   plaud_<session>.transcript.json  (segments with timings, for later processing)
///   plaud_<session>.txt              (readable, one timestamped line per segment)
/// index.json is not touched, so the Python tools stay compatible.
public struct Transcript: Codable, Equatable, Sendable {
    public struct Segment: Codable, Equatable, Sendable {
        public var start: Double
        public var end: Double
        public var text: String
        public init(start: Double, end: Double, text: String) {
            self.start = start; self.end = end; self.text = text
        }
    }

    public var model: String
    public var language: String
    public var created: Date
    /// Wall-clock time the transcription took.
    public var processingSeconds: Double
    public var segments: [Segment]

    public init(model: String, language: String, created: Date = Date(), processingSeconds: Double, segments: [Segment]) {
        self.model = model; self.language = language; self.created = created
        self.processingSeconds = processingSeconds; self.segments = segments
    }

    public var text: String { segments.map(\.text).joined(separator: " ") }
    public var isEmpty: Bool { segments.allSatisfy { $0.text.isEmpty } }

    public static func jsonURL(folder: URL, session: UInt32) -> URL { folder.appendingPathComponent("plaud_\(session).transcript.json") }
    public static func textURL(folder: URL, session: UInt32) -> URL { folder.appendingPathComponent("plaud_\(session).txt") }

    public func save(folder: URL, session: UInt32, started: Date) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        try enc.encode(self).write(to: Self.jsonURL(folder: folder, session: session), options: .atomic)
        try plainText(started: started).write(to: Self.textURL(folder: folder, session: session), atomically: true, encoding: .utf8)
    }

    public static func load(folder: URL, session: UInt32) -> Transcript? {
        guard let d = try? Data(contentsOf: jsonURL(folder: folder, session: session)) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(Transcript.self, from: d)
    }

    public static func remove(folder: URL, session: UInt32) {
        try? FileManager.default.removeItem(at: jsonURL(folder: folder, session: session))
        try? FileManager.default.removeItem(at: textURL(folder: folder, session: session))
    }

    public func plainText(started: Date) -> String {
        var s = "NotePin recording, \(started.formatted(date: .complete, time: .shortened))\n"
        s += "Transcribed on-device with \(model) (\(language))\n\n"
        if isEmpty { return s + "(no speech detected)\n" }
        for seg in segments where !seg.text.isEmpty { s += "[\(Self.stamp(seg.start))] \(seg.text)\n" }
        return s
    }

    /// 65 → "1:05", 3725 → "1:02:05".
    public static func stamp(_ seconds: Double) -> String {
        let t = max(0, Int(seconds))
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

extension RecordingStore.Item {
    public var transcriptURL: URL { Transcript.jsonURL(folder: folder, session: session) }
    public var transcriptTextURL: URL { Transcript.textURL(folder: folder, session: session) }
    public var hasTranscript: Bool { FileManager.default.fileExists(atPath: transcriptURL.path) }
    public var transcript: Transcript? { Transcript.load(folder: folder, session: session) }
}
