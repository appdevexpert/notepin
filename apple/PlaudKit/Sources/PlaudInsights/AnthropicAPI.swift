import Foundation

/// Messages API over plain HTTPS with streaming (there is no official Swift SDK). The key never leaves the
/// device except as the x-api-key header to api.anthropic.com.
public struct AnthropicAPI: TextEngine {
    public let key: String
    public var name: String { "Anthropic API" }
    static let base = URL(string: "https://api.anthropic.com/v1")!
    static let version = "2026-10-21"

    public init(key: String) { self.key = key }

    private func request(_ path: String) -> URLRequest {
        var r = URLRequest(url: Self.base.appendingPathComponent(path))
        r.setValue(key, forHTTPHeaderField: "x-api-key")
        r.setValue(Self.version, forHTTPHeaderField: "anthropic-version")
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        return r
    }

    /// Free check that the key works: lists one model.
    public func verify() async throws {
        var r = request("models"); r.url = URL(string: Self.base.absoluteString + "/models?limit=1")
        let (data, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw EngineError.http(code, Self.message(data)) }
    }

    public func run(_ req: EngineRequest, onText: @escaping @Sendable (String) -> Void) async throws -> EngineReply {
        let model = ClaudeModel.find(req.model)
        var r = request("messages")
        r.httpMethod = "POST"
        r.timeoutInterval = 900
        var body: [String: Any] = [
            "model": req.model,
            "max_tokens": req.maxTokens,
            "stream": true,
            "system": req.system,
            "messages": [["role": "user", "content": req.user]],
            // Thinking is adaptive (on by default) on these models; effort sets how hard it thinks.
            "output_config": ["effort": "medium"],
        ]
        if model?.fallbacks == true {
            // On a safety-classifier decline the API retries on Anthropic's recommended fallback model, same call.
            body["fallbacks"] = "default"
            r.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        }
        r.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, resp) = try await URLSession.shared.bytes(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            var data = Data()
            for try await b in bytes { data.append(b); if data.count > 64_000 { break } }
            throw EngineError.http(code, Self.message(data))
        }

        var text = "", served = req.model, stop: String?
        var inTok: Int?, outTok: Int?
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:"),
                  let d = line.dropFirst(5).trimmingCharacters(in: .whitespaces).data(using: .utf8),
                  let ev = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                  let type = ev["type"] as? String else { continue }
            switch type {
            case "message_start":
                let m = ev["message"] as? [String: Any]
                if let s = m?["model"] as? String { served = s }
                if let u = m?["usage"] as? [String: Any] { inTok = Self.inputTokens(u) }
            case "content_block_delta":
                // Only text deltas; thinking deltas and fallback boundary blocks are skipped. After a mid-stream
                // fallback the API keeps the partial text and continues it, so appending stays correct.
                if let delta = ev["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                   let t = delta["text"] as? String {
                    text += t
                    onText(text)
                }
            case "message_delta":
                if let delta = ev["delta"] as? [String: Any], let s = delta["stop_reason"] as? String { stop = s }
                if let u = ev["usage"] as? [String: Any] {
                    if let o = u["output_tokens"] as? Int { outTok = o }
                    if let i = Self.inputTokens(u), i > 0 { inTok = i }
                }
            case "error":
                let e = ev["error"] as? [String: Any]
                throw EngineError.http(529, e?["message"] as? String ?? "stream error")
            default: break
            }
        }
        // Check the stop reason before trusting the text.
        if stop == "refusal" { throw EngineError.refused }
        if stop == "max_tokens" { throw EngineError.truncated(text) }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw EngineError.empty }
        let cost = (inTok != nil && outTok != nil) ? (ClaudeModel.find(served) ?? model)?.cost(input: inTok!, output: outTok!) : nil
        return EngineReply(text: text, model: served, inputTokens: inTok, outputTokens: outTok, costUSD: cost)
    }

    private static func inputTokens(_ u: [String: Any]) -> Int? {
        let parts = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"].compactMap { u[$0] as? Int }
        return parts.isEmpty ? nil : parts.reduce(0, +)
    }

    static func message(_ data: Data) -> String {
        if let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let e = j["error"] as? [String: Any], let m = e["message"] as? String { return m }
        return String(decoding: data.prefix(300), as: UTF8.self)
    }
}
