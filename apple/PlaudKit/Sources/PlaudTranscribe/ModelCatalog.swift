import Foundation
import WhisperKit

/// The few Whisper models we offer, out of the ~40 Core ML builds on argmaxinc/whisperkit-coreml.
/// Only multilingual builds: the ".en" ones can't handle mixed-language speech.
public struct WhisperModel: Identifiable, Hashable, Sendable {
    public let id: String          // folder name in the Hugging Face repo
    public let title: String
    public let detail: String
    public let megabytes: Int      // download size, measured on huggingface.co (Nov 2026)
    public let recommended: Bool
}

public enum ModelCatalog {
    public static let repo = "argmaxinc/whisperkit-coreml"

    /// Filtered to what WhisperKit says this chip runs well.
    public static func models() -> [WhisperModel] {
        let supported = Set(WhisperKit.recommendedModels().supported)
        var out: [WhisperModel] = []
        // The A16+/M2+ list has the turbo build; the M1 list only the non-turbo one.
        let best: [(String, Int)] = [("openai_whisper-large-v3-v20240930_turbo_632MB", 646),
                                     ("openai_whisper-large-v3-v20240930_626MB", 627)]
        if let (id, mb) = best.first(where: { supported.contains($0.0) }) {
            out.append(WhisperModel(id: id, title: "Best accuracy",
                                    detail: "Whisper large-v3, compressed. Handles accents, noise and mixed languages best.",
                                    megabytes: mb, recommended: true))
        }
        if supported.contains("openai_whisper-small") {
            out.append(WhisperModel(id: "openai_whisper-small", title: "Balanced",
                                    detail: "Whisper small. Good on clear speech, weaker on accents and noise.",
                                    megabytes: 486, recommended: false))
        }
        if supported.contains("openai_whisper-base") {
            out.append(WhisperModel(id: "openai_whisper-base", title: "Fast",
                                    detail: "Whisper base. Smallest and quickest, but misses more words.",
                                    megabytes: 147, recommended: false))
        }
        return out
    }

    public static func model(_ id: String) -> WhisperModel? { models().first { $0.id == id } }
}
