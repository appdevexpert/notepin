import Foundation

/// What `claude auth status` reports. Defined on every platform so shared UI code compiles; only macOS can run it.
public struct ClaudeCodeStatus: Equatable, Sendable {
    public var path: String
    public var version: String?
    public var loggedIn: Bool
    /// "claude.ai" (subscription) or "console" / API key.
    public var authMethod: String?
    public var usesSubscription: Bool { authMethod == "claude.ai" }
}

#if os(macOS)

/// Runs the user's own, already signed-in Claude Code (`claude -p`) so text features use their Claude plan.
/// NotePin never reads or stores the login: Claude Code handles it. Each run is isolated: empty temp
/// working directory, no tools, no user/project settings, no hooks, no MCP servers, no slash commands or
/// skills, and no session saved to disk, so transcripts don't end up in ~/.claude or in any memory plugin.
public struct ClaudeCodeCLI: TextEngine {
    public let executable: URL
    public var name: String { "Claude Code" }

    public init(executable: URL) { self.executable = executable }

    public typealias Status = ClaudeCodeStatus

    /// Native installer, Homebrew and npm locations. GUI apps don't get the shell PATH, so look explicitly.
    public static func locate() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude", "/opt/homebrew/bin/claude",
                          "/usr/local/bin/claude", "\(home)/.npm-global/bin/claude", "\(home)/.bun/bin/claude"]
        return candidates.lazy.map { URL(fileURLWithPath: $0) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    public static func status(_ exe: URL) async -> Status {
        var st = Status(path: exe.path, version: nil, loggedIn: false, authMethod: nil)
        if let v = try? await capture(exe, ["--version"]) {
            st.version = v.split(separator: " ").first.map(String.init)
        }
        if let out = try? await capture(exe, ["auth", "status", "--json"]),
           let j = (try? JSONSerialization.jsonObject(with: Data(out.utf8))) as? [String: Any] {
            st.loggedIn = j["loggedIn"] as? Bool ?? false
            st.authMethod = j["authMethod"] as? String
        }
        return st
    }

    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        // An API key in the environment would make Claude Code bill the key instead of the plan.
        for k in ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT"] { env[k] = nil }
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
        return env
    }

    static func capture(_ exe: URL, _ args: [String]) async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            let p = Process()
            p.executableURL = exe; p.arguments = args; p.environment = environment
            p.currentDirectoryURL = FileManager.default.temporaryDirectory
            let out = Pipe(); p.standardOutput = out; p.standardError = Pipe(); p.standardInput = FileHandle.nullDevice
            p.terminationHandler = { _ in
                cont.resume(returning: String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
            }
            do { try p.run() } catch { cont.resume(throwing: error) }
        }
    }

    public func run(_ req: EngineRequest, onText: @escaping @Sendable (String) -> Void) async throws -> EngineReply {
        let cwd = FileManager.default.temporaryDirectory.appendingPathComponent("notepin-claude-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: cwd, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: cwd) }

        let p = Process()
        p.executableURL = executable
        p.currentDirectoryURL = cwd
        p.environment = Self.environment
        p.arguments = [
            "-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
            "--model", req.model, "--effort", "medium",
            "--tools", "",
            "--setting-sources", "",
            "--settings", #"{"disableAllHooks":true}"#,
            "--strict-mcp-config", "--disable-slash-commands", "--no-session-persistence",
            "--system-prompt", req.system,
        ]
        let inPipe = Pipe(), outPipe = Pipe(), errPipe = Pipe()
        p.standardInput = inPipe; p.standardOutput = outPipe; p.standardError = errPipe

        return try await withTaskCancellationHandler {
            try p.run()
            // Feed the prompt on another thread so a large transcript can't deadlock against stdout.
            let prompt = Data(req.user.utf8)
            DispatchQueue.global().async {
                try? inPipe.fileHandleForWriting.write(contentsOf: prompt)
                try? inPipe.fileHandleForWriting.close()
            }
            let errBox = ErrBox()
            DispatchQueue.global().async { errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile() }

            var text = "", final: String?, isError = false, served = req.model
            var inTok: Int?, outTok: Int?
            for try await line in outPipe.fileHandleForReading.bytes.lines {
                guard let j = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                      let type = j["type"] as? String else { continue }
                if type == "stream_event", let ev = j["event"] as? [String: Any] {
                    if ev["type"] as? String == "content_block_delta", let d = ev["delta"] as? [String: Any],
                       d["type"] as? String == "text_delta", let t = d["text"] as? String {
                        text += t; onText(text)
                    } else if ev["type"] as? String == "message_start",
                              let m = (ev["message"] as? [String: Any])?["model"] as? String {
                        served = m
                    }
                } else if type == "result" {
                    final = j["result"] as? String
                    isError = j["is_error"] as? Bool ?? false
                    if let u = j["usage"] as? [String: Any] {
                        inTok = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"]
                            .compactMap { u[$0] as? Int }.reduce(0, +)
                        outTok = u["output_tokens"] as? Int
                    }
                }
            }
            p.waitUntilExit()
            if isError || (final == nil && p.terminationStatus != 0) {
                let err = String(decoding: errBox.data ?? Data(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                throw EngineError.cli(Self.explain(final ?? err, code: p.terminationStatus))
            }
            let out = final ?? text
            guard !out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw EngineError.empty }
            return EngineReply(text: out, model: served, inputTokens: inTok, outputTokens: outTok, costUSD: nil)
        } onCancel: {
            if p.isRunning { p.terminate() }
        }
    }

    static func explain(_ msg: String, code: Int32) -> String {
        let m = msg.isEmpty ? "exit code \(code)" : String(msg.prefix(400))
        if m.localizedCaseInsensitiveContains("login") || m.localizedCaseInsensitiveContains("auth") {
            return "Claude Code isn't signed in. Open Terminal, run `claude`, and sign in with your Claude account. (\(m))"
        }
        return "Claude Code failed: \(m)"
    }
}

private final class ErrBox: @unchecked Sendable { var data: Data? }
#endif
