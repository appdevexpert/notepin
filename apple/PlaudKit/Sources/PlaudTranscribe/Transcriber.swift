import Foundation
import PlaudKit
import WhisperKit

/// Keeps one model in memory and transcribes files with it. Everything runs on-device.
public actor Transcriber {
    public let store: ModelStore
    private var kit: WhisperKit?
    private var loadedID: String?

    public init(store: ModelStore) { self.store = store }

    public var loadedModel: String? { loadedID }

    private func load(_ id: String) async throws -> WhisperKit {
        if let kit, loadedID == id { return kit }
        await unload()
        guard let folder = store.modelFolder(id) else {
            throw TranscribeError.modelMissing(id)
        }
        let k = try await WhisperKit(WhisperKitConfig(
            model: id, downloadBase: store.base(id), modelFolder: folder.path, tokenizerFolder: store.base(id),
            verbose: false, logLevel: .none, load: true, download: false))
        kit = k; loadedID = id
        return k
    }

    public func unload() async {
        if let kit { await kit.unloadModels() }
        kit = nil; loadedID = nil
    }

    /// `language` nil = auto-detect. `progress` gets 0…1 roughly every half second.
    public func transcribe(_ audio: URL, model id: String, language: String?,
                           progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Transcript {
        let kit = try await load(id)
        var o = DecodingOptions(verbose: false, task: .transcribe, language: language,
                                temperatureFallbackCount: 3, detectLanguage: language == nil,
                                skipSpecialTokens: true, withoutTimestamps: false)
        // Split on silence so long recordings decode in parallel windows and don't drift.
        o.chunkingStrategy = .vad
        let t0 = Date()
        let watcher = Task { [kit] in
            while !Task.isCancelled {
                progress(min(1, kit.progress.fractionCompleted))
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        defer { watcher.cancel() }
        let results = try await kit.transcribe(audioPath: audio.path, decodeOptions: o)
        try Task.checkCancellation()
        let segments = results
            .flatMap(\.segments)
            .sorted { $0.start < $1.start }
            .map { Transcript.Segment(start: Double($0.start), end: Double($0.end),
                                      text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines)) }
            // Whisper writes markers like "[BLANK_AUDIO]" or "(MUSIC)" for non-speech: drop them.
            .filter { !$0.text.isEmpty && $0.text.range(of: #"^[\[\(][A-Za-z _]+[\]\)]$"#, options: .regularExpression) == nil }
        return Transcript(model: id, language: results.first?.language ?? language ?? "?",
                          processingSeconds: Date().timeIntervalSince(t0), segments: segments)
    }
}

public enum TranscribeError: Error, CustomStringConvertible {
    case modelMissing(String)
    case noAudio(UInt32)
    public var description: String {
        switch self {
        case .modelMissing(let id): return "model \(id) is not downloaded"
        case .noAudio(let s): return "recording \(s) has no decoded audio"
        }
    }
}

extension RecordingStore.Item {
    /// Best file to feed Whisper: the CAF (Opus) decodes natively through AVFoundation.
    public var transcribableURL: URL? { cafURL ?? playableURL }
}
