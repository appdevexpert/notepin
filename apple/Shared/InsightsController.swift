import Foundation
import PlaudInsights
import PlaudKit
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Titles (Apple on-device) and Claude features (summaries, action items, cleanup, questions, daily digests).
/// Claude runs through the user's own Claude Code on the Mac (their plan) or their own API key. Nothing is
/// sent anywhere until the user connects one of those in Settings.
@MainActor
final class InsightsController: ObservableObject {
    static let shared = InsightsController()

    enum Provider: String, CaseIterable, Identifiable {
        case none, claudeCode, apiKey
        var id: String { rawValue }
        var title: String {
            switch self {
            case .none: return "Off"
            case .claudeCode: return "Claude Code on this Mac"
            case .apiKey: return "Anthropic API key"
            }
        }
        static var available: [Provider] {
            #if os(macOS)
            return [.none, .claudeCode, .apiKey]
            #else
            return [.none, .apiKey]
            #endif
        }
    }

    enum CLIState: Equatable {
        case checking, missing
        case found(ClaudeCodeStatus)
    }

    /// A running or failed job: one recording + kind, an ask, or a day's digest.
    struct Job: Hashable {
        let target: String   // "s:<session>" or "d:<yyyy-MM-dd>"
        let kind: String     // InsightKind raw, "ask", "digest"
        static func rec(_ s: UInt32, _ k: String) -> Job { Job(target: "s:\(s)", kind: k) }
        static func day(_ d: String) -> Job { Job(target: "d:\(d)", kind: "digest") }
    }

    @Published var provider: Provider { didSet { defaults.set(provider.rawValue, forKey: K.provider); if provider == .claudeCode { refreshCLI() } } }
    @Published var model: String { didSet { defaults.set(model, forKey: K.model) } }
    @Published var autoTitles: Bool { didSet { defaults.set(autoTitles, forKey: K.autoTitles); if autoTitles { backfillTitles() } } }
    @Published var autoSummary: Bool { didSet { defaults.set(autoSummary, forKey: K.autoSummary) } }
    @Published private(set) var apiKeyMasked: String?
    @Published private(set) var cli: CLIState = .checking
    @Published private(set) var onDevice: OnDevice.State = OnDevice.state
    /// Live streamed text per running job.
    @Published private(set) var running: [Job: String] = [:]
    @Published private(set) var errors: [Job: String] = [:]
    @Published private(set) var titling: UInt32?
    @Published private(set) var titleQueue: [UInt32] = []
    /// Bumped whenever an insights or digest file is written.
    @Published private(set) var revision = 0
    @Published var testResult: String?

    private let defaults = UserDefaults.standard
    private enum K {
        static let provider = "ai.provider", model = "ai.model", autoTitles = "ai.autoTitles", autoSummary = "ai.autoSummary"
    }
    private var tasks: [Job: Task<Void, Never>] = [:]
    private var titleWorker: Task<Void, Never>?

    private init() {
        let p = Provider(rawValue: UserDefaults.standard.string(forKey: K.provider) ?? "") ?? .none
        provider = Provider.available.contains(p) ? p : .none
        model = defaults.string(forKey: K.model) ?? ClaudeModel.defaultID
        autoTitles = defaults.object(forKey: K.autoTitles) as? Bool ?? true
        autoSummary = defaults.object(forKey: K.autoSummary) as? Bool ?? false
        apiKeyMasked = APIKeyStore.load().map(APIKeyStore.masked)
        refreshCLI()
        // Title anything transcribed while titles were off or before this feature existed.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            InsightsController.shared.backfillTitles()
        }
    }

    // MARK: setup

    var claudeReady: Bool {
        switch provider {
        case .none: return false
        case .apiKey: return apiKeyMasked != nil
        case .claudeCode: if case .found(let s) = cli { return s.loggedIn } else { return false }
        }
    }

    /// Short line for strips and footers.
    var claudeSummary: String {
        switch provider {
        case .none: return "Claude is off"
        case .apiKey: return apiKeyMasked == nil ? "Add your API key to use Claude" : "Claude \(ClaudeModel.title(model)) · your API key"
        case .claudeCode:
            switch cli {
            case .checking: return "Checking Claude Code…"
            case .missing: return "Claude Code not found"
            case .found(let s): return s.loggedIn ? "Claude \(ClaudeModel.title(model)) · your Claude plan" : "Claude Code isn't signed in"
            }
        }
    }

    func refreshCLI() {
        #if os(macOS)
        guard let exe = ClaudeCodeCLI.locate() else { cli = .missing; return }
        cli = .checking
        Task { cli = .found(await ClaudeCodeCLI.status(exe)) }
        #else
        cli = .missing
        #endif
    }

    func refreshOnDevice() { onDevice = OnDevice.state }

    func saveAPIKey(_ raw: String) async -> String? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.hasPrefix("sk-ant-") else { return "That doesn't look like an Anthropic API key (they start with sk-ant-)." }
        do {
            try await AnthropicAPI(key: key).verify()
            try APIKeyStore.save(key)
            apiKeyMasked = APIKeyStore.masked(key)
            if provider == .none { provider = .apiKey }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func removeAPIKey() {
        APIKeyStore.remove()
        apiKeyMasked = nil
    }

    private func makeEngine() throws -> TextEngine {
        switch provider {
        case .none: throw EngineError.notConfigured("Connect Claude in Settings first.")
        case .apiKey:
            guard let k = APIKeyStore.load() else { throw EngineError.notConfigured("Add your Anthropic API key in Settings.") }
            return AnthropicAPI(key: k)
        case .claudeCode:
            #if os(macOS)
            guard let exe = ClaudeCodeCLI.locate() else { throw EngineError.notConfigured("Claude Code isn't installed on this Mac.") }
            return ClaudeCodeCLI(executable: exe)
            #else
            throw EngineError.notConfigured("Claude Code works in the Mac app only.")
            #endif
        }
    }

    /// Tiny real request through the chosen provider (a few tokens).
    func test() {
        testResult = "Testing…"
        Task {
            do {
                let e = try makeEngine()
                let r = try await e.run(EngineRequest(system: "Reply with exactly the word OK.", user: "Connection test.",
                                                      model: model, maxTokens: 1024)) { _ in }
                testResult = "Connected: \(ClaudeModel.title(r.model)) via \(e.name) replied “\(r.text.prefix(20))”."
            } catch { testResult = error.localizedDescription }
        }
    }

    // MARK: reading

    func insights(_ item: RecordingStore.Item) -> Insights { _ = revision; return item.insights }
    func title(_ item: RecordingStore.Item) -> String? { insights(item).title }
    func digest(_ day: String) -> Digest? { _ = revision; return Digest.load(root: SyncController.shared.folder, day: day) }
    func isRunning(_ j: Job) -> Bool { running[j] != nil }

    // MARK: titles (on-device)

    /// Called after a transcript is written.
    func transcriptSaved(_ item: RecordingStore.Item) {
        if autoTitles { queueTitle([item]) }
        if autoSummary, claudeReady, item.insights.notes == nil { writeNotes(item) }
    }

    /// Titles every transcribed recording that has no title for its current transcript.
    func backfillTitles() {
        guard autoTitles else { return }
        refreshOnDevice()
        let need = SyncController.shared.items.filter { i in
            guard let t = i.transcript else { return false }
            let ins = i.insights
            return ins.titleSource != t.created
        }
        queueTitle(need)
    }

    func queueTitle(_ items: [RecordingStore.Item], force: Bool = false) {
        refreshOnDevice()
        guard onDevice == .available else { return }
        for i in items where titling != i.session && !titleQueue.contains(i.session) { titleQueue.append(i.session) }
        guard titleWorker == nil, !titleQueue.isEmpty else { return }
        titleWorker = Task {
            while let s = titleQueue.first {
                titleQueue.removeFirst()
                guard let item = SyncController.shared.items.first(where: { $0.session == s }), let t = item.transcript else { continue }
                titling = s
                var ins = item.insights
                do {
                    let g = try await OnDevice.gist(t)
                    ins.title = g.title; ins.excerpt = g.excerpt; ins.titleNote = nil; ins.titleSource = t.created
                } catch let f as OnDevice.Failure {
                    if f.transient { titling = nil; break }
                    ins.titleNote = f.localizedDescription; ins.titleSource = t.created
                } catch {
                    ins.titleNote = "No title: \(error.localizedDescription)"; ins.titleSource = t.created
                }
                try? ins.save(folder: item.folder, session: item.session)
                revision += 1
                titling = nil
            }
            titleWorker = nil
        }
    }

    func retitle(_ item: RecordingStore.Item) {
        var ins = item.insights
        ins.titleSource = nil
        try? ins.save(folder: item.folder, session: item.session)
        queueTitle([item])
    }

    // MARK: Claude

    func generate(_ kind: InsightKind, _ item: RecordingStore.Item) {
        guard let t = item.transcript else { return }
        let req = EngineRequest(system: Prompts.system, user: Prompts.user(kind, item, t), model: model, maxTokens: kind.maxTokens)
        start(.rec(item.session, kind.rawValue), req) { reply, via in
            var ins = item.insights
            ins.results[kind.rawValue] = ClaudeResult(kind: kind.rawValue, reply: reply, via: via, source: t.created)
            try ins.save(folder: item.folder, session: item.session)
        }
    }

    func ask(_ question: String, _ item: RecordingStore.Item) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, let t = item.transcript else { return }
        let req = EngineRequest(system: Prompts.system, user: Prompts.ask(q, item, t), model: model, maxTokens: 16000)
        start(.rec(item.session, "ask"), req) { reply, via in
            var ins = item.insights
            ins.asks.insert(ClaudeResult(kind: "ask", prompt: q, reply: reply, via: via, source: t.created), at: 0)
            try ins.save(folder: item.folder, session: item.session)
        }
    }

    func deleteAsk(_ id: UUID, _ item: RecordingStore.Item) {
        var ins = item.insights
        ins.asks.removeAll { $0.id == id }
        try? ins.save(folder: item.folder, session: item.session)
        revision += 1
    }

    /// Recordings of one day that have a transcript, oldest first.
    func dayItems(_ day: String) -> [RecordingStore.Item] {
        SyncController.shared.items.filter { $0.dayKey == day && $0.hasTranscript }.sorted { $0.session < $1.session }
    }

    func makeDigest(_ day: String) {
        let items = dayItems(day)
        let recs = items.compactMap { i in i.transcript.map { (i, $0, i.insights.title) } }
        guard !recs.isEmpty else { return }
        let newest = recs.map(\.1.created).max()
        let req = EngineRequest(system: Prompts.system, user: Prompts.digest(day: day, recs), model: model, maxTokens: 16000)
        let root = SyncController.shared.folder
        start(.day(day), req) { reply, via in
            try Digest(day: day, sessions: items.map(\.session),
                       result: ClaudeResult(kind: "digest", reply: reply, via: via, source: newest)).save(root: root)
        }
    }

    /// Recordings transcribed after the digest was made, or recordings added to that day since.
    func digestIsStale(_ d: Digest) -> Bool {
        let items = dayItems(d.day)
        return Set(items.map(\.session)) != Set(d.sessions)
            || items.contains { ($0.transcript?.created ?? .distantPast) > (d.result.source ?? .distantFuture) }
    }

    func cancel(_ j: Job) { tasks[j]?.cancel() }

    // MARK: notes, chat, titles the user types

    func writeNotes(_ item: RecordingStore.Item) {
        guard let t = item.transcript else { return }
        let req = EngineRequest(system: Prompts.system, user: Prompts.notes(item, t), model: model, maxTokens: 8000)
        start(.rec(item.session, "notes"), req) { reply, via in
            guard let n = JSONReply.notes(reply.text, model: reply.model, via: via, source: t.created) else {
                throw EngineError.cli("Claude’s reply couldn’t be read. Try again.")
            }
            var ins = item.insights
            // Keep ticks on to-dos that are still there.
            let done = Set((ins.notes?.actions ?? []).filter(\.done).map(\.text))
            var fresh = n
            fresh.actions = n.actions.map { var a = $0; a.done = done.contains(a.text); return a }
            ins.notes = fresh
            try ins.save(folder: item.folder, session: item.session)
        }
    }

    func toggleAction(_ item: RecordingStore.Item, _ id: UUID) {
        var ins = item.insights
        guard var n = ins.notes, let i = n.actions.firstIndex(where: { $0.id == id }) else { return }
        n.actions[i].done.toggle()
        ins.notes = n
        try? ins.save(folder: item.folder, session: item.session)
        revision += 1
    }

    func rename(_ item: RecordingStore.Item, _ title: String) {
        var ins = item.insights
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        ins.userTitle = t.isEmpty ? nil : t
        try? ins.save(folder: item.folder, session: item.session)
        revision += 1
    }

    func setLanguage(_ item: RecordingStore.Item, _ code: String?) {
        var ins = item.insights
        ins.language = code
        try? ins.save(folder: item.folder, session: item.session)
        revision += 1
    }

    func chat(_ item: RecordingStore.Item) -> [ChatMessage] { insights(item).chat ?? [] }

    /// Sends a question (or follow-up). Typed questions wait if AI isn't set up yet (the caller keeps the text).
    func send(_ question: String, _ item: RecordingStore.Item) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, let t = item.transcript else { return }
        var ins = item.insights
        var history = ins.chat ?? []
        history.append(ChatMessage(role: .user, text: q))
        ins.chat = history
        try? ins.save(folder: item.folder, session: item.session)
        revision += 1
        let req = EngineRequest(system: Prompts.system, user: Prompts.chat(history, item, t), model: model, maxTokens: 8000)
        start(.rec(item.session, "chat"), req) { reply, _ in
            if Task.isCancelled { return }
            var ins = item.insights
            var h = ins.chat ?? []
            h.append(ChatMessage(role: .assistant, text: reply.text.trimmingCharacters(in: .whitespacesAndNewlines)))
            ins.chat = h
            try ins.save(folder: item.folder, session: item.session)
        }
    }

    /// Stop the answer being written. What was written so far is kept and marked as stopped.
    func stopChat(_ item: RecordingStore.Item) {
        let j = Job.rec(item.session, "chat")
        let partial = running[j] ?? ""
        tasks[j]?.cancel()
        var ins = item.insights
        var h = ins.chat ?? []
        h.append(ChatMessage(role: .assistant, text: partial, stopped: true))
        ins.chat = h
        try? ins.save(folder: item.folder, session: item.session)
        revision += 1
    }

    func clearChat(_ item: RecordingStore.Item) {
        var ins = item.insights
        ins.chat = nil
        try? ins.save(folder: item.folder, session: item.session)
        errors[.rec(item.session, "chat")] = nil
        revision += 1
    }

    func clearError(_ j: Job) { errors[j] = nil }

    /// Daily digest as structured JSON (brief, to-dos, worth keeping).
    func writeDigest(_ day: String) {
        let items = dayItems(day)
        let recs = items.compactMap { i in i.transcript.map { (i, $0, i.insights.displayTitle) } }
        guard !recs.isEmpty else { return }
        let newest = recs.map(\.1.created).max()
        let req = EngineRequest(system: Prompts.system, user: Prompts.digestJSON(day: day, recs), model: model, maxTokens: 8000)
        let root = SyncController.shared.folder
        start(.day(day), req) { reply, via in
            guard JSONReply.digest(reply.text) != nil else { throw EngineError.cli("Claude’s reply couldn’t be read. Try again.") }
            try Digest(day: day, sessions: items.map(\.session),
                       result: ClaudeResult(kind: "digest", reply: reply, via: via, source: newest)).save(root: root)
        }
    }

    /// Plain-words problem for a failed Claude job: title and what to do.
    static func explain(_ message: String) -> (title: String, body: String) {
        let m = message.lowercased()
        if m.contains("limit") || m.contains("429") || m.contains("usage") {
            return ("You’ve reached your Claude limit", "Your plan has no messages left right now. Try again later, or use an API key instead.")
        }
        if m.contains("not logged in") || m.contains("sign") || m.contains("401") || m.contains("rejected") {
            return ("Claude is signed out", "Sign in to Claude again, or check your API key in AI settings.")
        }
        if m.contains("internet") || m.contains("offline") || m.contains("network") || m.contains("connection") {
            return ("You’re offline", "Claude needs the internet. The transcript and audio still work.")
        }
        if m.contains("connect claude") || m.contains("not installed") || m.contains("add your") {
            return ("AI isn’t set up", "Connect your Claude plan or an API key in Settings.")
        }
        return ("Something went wrong", message)
    }

    private func start(_ job: Job, _ req: EngineRequest, save: @escaping (EngineReply, String) throws -> Void) {
        guard tasks[job] == nil else { return }
        let engine: TextEngine
        do { engine = try makeEngine() } catch { errors[job] = error.localizedDescription; return }
        errors[job] = nil
        running[job] = ""
        #if os(iOS)
        let bg = UIApplication.shared.beginBackgroundTask(withName: "Claude") {
            MainActor.assumeIsolated { InsightsController.shared.tasks[job]?.cancel() }
        }
        #endif
        tasks[job] = Task {
            do {
                let reply = try await engine.run(req) { text in
                    Task { @MainActor in
                        let c = InsightsController.shared
                        if c.running[job] != nil { c.running[job] = text }
                    }
                }
                try save(reply, engine.name)
                SyncController.shared.append("claude \(job.kind) for \(job.target): \(reply.model) via \(engine.name), in \(reply.inputTokens ?? 0) / out \(reply.outputTokens ?? 0) tokens")
                revision += 1
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled {
                    errors[job] = error.localizedDescription
                    SyncController.shared.append("claude \(job.kind) for \(job.target) failed: \(error.localizedDescription)")
                }
            }
            running[job] = nil
            tasks[job] = nil
            #if os(iOS)
            UIApplication.shared.endBackgroundTask(bg)
            #endif
        }
    }
}
