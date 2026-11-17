import Foundation

public struct EngineRequest: Sendable {
    public var system: String
    public var user: String
    public var model: String
    public var maxTokens: Int
    public init(system: String, user: String, model: String, maxTokens: Int) {
        self.system = system; self.user = user; self.model = model; self.maxTokens = maxTokens
    }
}

public struct EngineReply: Sendable {
    public var text: String
    public var model: String
    public var inputTokens: Int?
    public var outputTokens: Int?
    public var costUSD: Double?
}

/// Something that turns a prompt into text: the Anthropic API (user's key) or the user's own Claude Code.
public protocol TextEngine: Sendable {
    var name: String { get }
    /// `onText` gets the full text so far, from a background thread, as it streams.
    func run(_ r: EngineRequest, onText: @escaping @Sendable (String) -> Void) async throws -> EngineReply
}

public enum EngineError: LocalizedError {
    case notConfigured(String)
    case http(Int, String)
    case refused
    case truncated(String)
    case cli(String)
    case empty

    public var errorDescription: String? {
        switch self {
        case .notConfigured(let s): return s
        case let .http(code, msg):
            switch code {
            case 401: return "The API key was rejected (401). Check it in Settings."
            case 429: return "Rate limited by Anthropic (429). Try again in a minute. \(msg)"
            case 529: return "Anthropic is overloaded right now (529). Try again shortly."
            default: return "Anthropic API error \(code): \(msg)"
            }
        case .refused: return "Claude declined this request."
        case .truncated: return "The reply hit the length limit and was cut off."
        case .cli(let s): return s
        case .empty: return "Claude returned no text."
        }
    }
}

/// Models offered in Settings. Prices are per million tokens (input, output) on the API.
public struct ClaudeModel: Identifiable, Sendable, Hashable {
    public let id: String
    public let title: String
    public let detail: String
    public let inPrice: Double
    public let outPrice: Double
    /// Server-side refusal fallback exists for Opus 5.5 and Sonnet 5.5, not Haiku 5.5.
    public let fallbacks: Bool

    public static let all: [ClaudeModel] = [
        .init(id: "claude-opus-5-5", title: "Opus 5.5", detail: "Best quality. Recommended for digests.", inPrice: 4, outPrice: 20, fallbacks: true),
        .init(id: "claude-sonnet-5-5", title: "Sonnet 5.5", detail: "Faster, half the price.", inPrice: 2, outPrice: 10, fallbacks: true),
        .init(id: "claude-haiku-5-5", title: "Haiku 5.5", detail: "Fastest and cheapest. Fine for summaries.", inPrice: 0.10, outPrice: 0.50, fallbacks: false),
    ]
    public static let defaultID = "claude-opus-5-5"

    public static func find(_ id: String) -> ClaudeModel? { all.first { id.hasPrefix($0.id) } }
    public static func title(_ id: String) -> String { find(id)?.title ?? id }

    /// Rough API cost of summarizing one hour of speech (~12k tokens in, ~1.5k out).
    public var perHour: String {
        let c = 12_000 * inPrice / 1e6 + 1_500 * outPrice / 1e6
        return c < 0.01 ? "under 1¢ per hour of audio" : "about \(Int((c * 100).rounded()))¢ per hour of audio"
    }

    public func cost(input: Int, output: Int) -> Double {
        // Haiku 5.5 is billed at 5× above 100K-token prompts.
        let mult = (id == "claude-haiku-5-5" && input > 100_000) ? 5.0 : 1.0
        return (Double(input) * inPrice + Double(output) * outPrice) * mult / 1e6
    }
}
