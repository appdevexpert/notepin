import PlaudInsights
import PlaudKit
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// MARK: - Settings

/// "Titles & Claude" settings. Same view on Mac and iPhone.
struct AISettingsView: View {
    @EnvironmentObject var ai: InsightsController
    @EnvironmentObject var sync: SyncController
    @State private var keyField = ""
    @State private var keyError: String?
    @State private var savingKey = false

    private var untitled: Int {
        _ = ai.revision
        return sync.items.filter { i in i.hasTranscript && i.insights.titleSource == nil }.count
    }

    var body: some View {
        Form {
            Section {
                Toggle("Title new recordings automatically", isOn: $ai.autoTitles)
                if ai.onDevice != .available {
                    Text(ai.onDevice.message).font(.callout).foregroundStyle(.secondary)
                } else if let s = ai.titling {
                    HStack { ProgressView().controlSize(.small); Text("Titling \(sync.items.first { $0.session == s }?.started.formatted(date: .abbreviated, time: .shortened) ?? "")… \(ai.titleQueue.count) more") }
                        .font(.callout)
                } else if untitled > 0 {
                    Button("Title \(untitled) recording\(untitled == 1 ? "" : "s") now") { ai.backfillTitles() }
                        .disabled(!ai.autoTitles)
                }
            } header: {
                Text("Titles · on this \(TranscriptionController.deviceName)")
            } footer: {
                Text("Apple's on-device model writes a short title and one-line excerpt for each transcript. Free, offline, nothing leaves this \(TranscriptionController.deviceName).")
            }

            Section {
                Picker("Connect with", selection: $ai.provider) {
                    ForEach(InsightsController.Provider.available) { Text($0.title).tag($0) }
                }
                switch ai.provider {
                case .none: EmptyView()
                case .claudeCode: claudeCodeRows
                case .apiKey: apiKeyRows
                }
            } header: {
                Text("Claude · summaries, action items, digests")
            } footer: {
                Text(providerFooter)
            }

            if ai.provider != .none {
                Section {
                    Picker("Model", selection: $ai.model) {
                        ForEach(ClaudeModel.all) { m in Text(m.title).tag(m.id) }
                    }
                    if let m = ClaudeModel.find(ai.model) {
                        Text(ai.provider == .apiKey ? "\(m.detail) Summaries cost \(m.perHour) on your key."
                             : "\(m.detail) Counts toward your Claude plan's usage limits.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Toggle("Summarize new recordings automatically", isOn: $ai.autoSummary)
                    HStack {
                        Button("Test Connection") { ai.test() }.disabled(!ai.claudeReady)
                        if let r = ai.testResult { Text(r).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                    }
                } footer: {
                    Text("Only transcript text is sent, and only when you ask, or for new recordings if automatic summaries are on. Audio never leaves this \(TranscriptionController.deviceName). Results are saved next to each recording.")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { ai.refreshOnDevice(); if ai.provider == .claudeCode { ai.refreshCLI() } }
    }

    private var providerFooter: String {
        switch ai.provider {
        case .none:
            #if os(macOS)
            return "Use your Claude subscription through Claude Code, or your own Anthropic API key."
            #else
            return "Use your own Anthropic API key. (On a Mac, NotePin Bar can also use your Claude subscription through Claude Code.)"
            #endif
        case .claudeCode:
            return "Runs the Claude Code already signed in on this Mac, so it uses your Claude plan. NotePin never sees your login. Each run is isolated: empty folder, no tools, no plugins, hooks, MCP servers or memory, and no saved session."
        case .apiKey:
            return "Billed to your Anthropic account. The key is stored in this \(TranscriptionController.deviceName)'s Keychain and is only sent to api.anthropic.com."
        }
    }

    @ViewBuilder private var claudeCodeRows: some View {
        switch ai.cli {
        case .checking:
            HStack { ProgressView().controlSize(.small); Text("Looking for Claude Code…") }
        case .missing:
            VStack(alignment: .leading, spacing: 4) {
                Label("Claude Code isn't installed", systemImage: "xmark.circle").foregroundStyle(.red)
                Text("Install it from claude.com/claude-code, run `claude` once in Terminal and sign in with your Claude account, then check again.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button("Check Again") { ai.refreshCLI() }
        case .found(let s):
            if s.loggedIn {
                Label(s.usesSubscription ? "Signed in with your Claude plan" : "Signed in (\(s.authMethod ?? "API"))", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("Claude Code \(s.version ?? "") · \(s.path)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Claude Code isn't signed in", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                    Text("Open Terminal, run `claude`, sign in with your Claude account, then check again.").font(.caption).foregroundStyle(.secondary)
                }
                Button("Check Again") { ai.refreshCLI() }
            }
        }
    }

    @ViewBuilder private var apiKeyRows: some View {
        if let masked = ai.apiKeyMasked {
            HStack {
                Label("Key \(masked)", systemImage: "key.fill")
                Spacer()
                Button("Remove", role: .destructive) { ai.removeAPIKey() }
            }
        } else {
            SecureField("sk-ant-…", text: $keyField)
                #if os(iOS)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                #endif
            HStack {
                Button(savingKey ? "Checking…" : "Save Key") {
                    savingKey = true
                    Task {
                        keyError = await ai.saveAPIKey(keyField)
                        if keyError == nil { keyField = "" }
                        savingKey = false
                    }
                }
                .disabled(keyField.isEmpty || savingKey)
                Spacer()
                Text("Create one in the Claude Console").font(.caption).foregroundStyle(.secondary)
            }
            if let e = keyError { Text(e).font(.caption).foregroundStyle(.red) }
        }
    }
}

// MARK: - Results

/// Summary / Action Items / Clean Transcript for one recording.
struct ClaudePane: View {
    @EnvironmentObject var ai: InsightsController
    let item: RecordingStore.Item
    let kind: InsightKind
    /// Start generating when opened and there's nothing yet (the user tapped "Summarize").
    var autoStart = false
    let onSetUp: () -> Void

    var body: some View {
        let job = InsightsController.Job.rec(item.session, kind.rawValue)
        let res = ai.insights(item).result(kind)
        VStack(alignment: .leading, spacing: 12) {
            if let live = ai.running[job] {
                Streaming(text: live) { ai.cancel(job) }
            } else if let r = res {
                if r.source != nil, r.source != item.transcript?.created {
                    StaleNote("Made from an earlier transcript.") { ai.generate(kind, item) }
                }
                MarkdownText(text: r.text)
                ResultFooter(result: r) { ai.generate(kind, item) }
            } else if !ai.claudeReady {
                SetUpClaude(onSetUp: onSetUp)
            } else {
                Start(verb: kind.verb, symbol: kind.symbol) { ai.generate(kind, item) }
            }
            if let e = ai.errors[job] { ErrorText(e) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            if autoStart, res == nil, ai.claudeReady, !ai.isRunning(job), ai.errors[job] == nil { ai.generate(kind, item) }
        }
    }
}

/// Free-form questions about one recording.
struct AskPane: View {
    @EnvironmentObject var ai: InsightsController
    let item: RecordingStore.Item
    let onSetUp: () -> Void
    @State private var question = ""
    @FocusState private var focused: Bool

    static let suggestions = ["What did I commit to?", "List every name and number mentioned", "Draft a follow-up message", "Translate to English"]

    var body: some View {
        let job = InsightsController.Job.rec(item.session, "ask")
        let asks = ai.insights(item).asks
        VStack(alignment: .leading, spacing: 14) {
            if !ai.claudeReady {
                SetUpClaude(onSetUp: onSetUp)
            } else {
                HStack(alignment: .bottom) {
                    TextField("Ask Claude about this recording…", text: $question, axis: .vertical)
                        .lineLimit(1...5)
                        .textFieldStyle(.roundedBorder)
                        .focused($focused)
                        .onSubmit(send)
                    Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                        .buttonStyle(.borderless)
                        .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty || ai.isRunning(job))
                }
                if asks.isEmpty && !ai.isRunning(job) {
                    FlowChips(items: Self.suggestions) { question = $0; send() }
                }
            }
            if let live = ai.running[job] { Streaming(text: live) { ai.cancel(job) } }
            if let e = ai.errors[job] { ErrorText(e) }
            ForEach(asks) { a in
                VStack(alignment: .leading, spacing: 8) {
                    Text(a.prompt ?? "").font(.headline)
                    MarkdownText(text: a.text)
                    HStack {
                        Text(a.footnote).font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        CopyButton(text: a.text)
                        Button(role: .destructive) { ai.deleteAsk(a.id, item) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 4)
                Divider()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func send() {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        ai.ask(q, item)
        question = ""
        focused = false
    }
}

/// A day's digest across all its transcribed recordings.
struct DigestPane: View {
    @EnvironmentObject var ai: InsightsController
    @EnvironmentObject var sync: SyncController
    let day: String
    let onSetUp: () -> Void

    var body: some View {
        let _ = ai.revision
        let job = InsightsController.Job.day(day)
        let items = ai.dayItems(day)
        let all = sync.items.filter { $0.dayKey == day }
        let d = ai.digest(day)
        VStack(alignment: .leading, spacing: 12) {
            Text("\(all.count) recording\(all.count == 1 ? "" : "s") · \(items.count) transcribed")
                .font(.caption).foregroundStyle(.secondary)
            if let live = ai.running[job] {
                Streaming(text: live) { ai.cancel(job) }
            } else if let d {
                if ai.digestIsStale(d) {
                    StaleNote("Recordings changed since this digest was written.") { ai.makeDigest(day) }
                }
                MarkdownText(text: d.result.text)
                ResultFooter(result: d.result) { ai.makeDigest(day) }
            } else if items.isEmpty {
                Text("No transcripts for this day yet. Transcribe its recordings first.").foregroundStyle(.secondary)
            } else if !ai.claudeReady {
                SetUpClaude(onSetUp: onSetUp)
            } else {
                Start(verb: "Write Daily Digest", symbol: "sun.max") { ai.makeDigest(day) }
                Text("Claude reads all \(items.count) transcript\(items.count == 1 ? "" : "s") from this day and writes an overview, timeline, decisions, to-dos and facts worth keeping.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let e = ai.errors[job] { ErrorText(e) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Pieces

private struct Streaming: View {
    let text: String
    let stop: () -> Void
    var body: some View {
        HStack {
            ProgressView().controlSize(.small)
            Text(text.isEmpty ? "Claude is reading the transcript…" : "Claude is writing…").foregroundStyle(.secondary)
            Spacer()
            Button("Stop", action: stop).buttonStyle(.borderless)
        }
        if !text.isEmpty { MarkdownText(text: text) }
    }
}

private struct Start: View {
    let verb: String
    let symbol: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { Label(verb, systemImage: symbol) }.buttonStyle(.borderedProminent)
    }
}

struct SetUpClaude: View {
    let onSetUp: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Connect Claude to use this").font(.headline)
            #if os(macOS)
            Text("Use your Claude subscription through Claude Code on this Mac, or your own Anthropic API key.")
                .foregroundStyle(.secondary)
            #else
            Text("Add your own Anthropic API key. Only the transcript text is sent, never the audio.").foregroundStyle(.secondary)
            #endif
            Button("Set Up Claude…", action: onSetUp).buttonStyle(.bordered)
        }
    }
}

private struct StaleNote: View {
    let text: String
    let regenerate: () -> Void
    init(_ text: String, regenerate: @escaping () -> Void) { self.text = text; self.regenerate = regenerate }
    var body: some View {
        HStack {
            Label(text, systemImage: "exclamationmark.arrow.circlepath").font(.caption).foregroundStyle(.orange)
            Spacer()
            Button("Regenerate", action: regenerate).buttonStyle(.borderless).font(.caption)
        }
    }
}

private struct ResultFooter: View {
    let result: ClaudeResult
    let regenerate: () -> Void
    var body: some View {
        HStack(spacing: 14) {
            Text(result.footnote).font(.caption2).foregroundStyle(.secondary)
            Spacer()
            CopyButton(text: result.text)
            ShareLink(item: result.text) { Image(systemName: "square.and.arrow.up") }.buttonStyle(.borderless)
            Button(action: regenerate) { Image(systemName: "arrow.clockwise") }.buttonStyle(.borderless).help("Regenerate")
        }
        .padding(.top, 4)
    }
}

private struct ErrorText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.footnote).foregroundStyle(.red).textSelection(.enabled) }
}

struct CopyButton: View {
    let text: String
    @State private var copied = false
    var body: some View {
        Button {
            #if os(iOS)
            UIPasteboard.general.string = text
            #else
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
            #endif
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
        } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc") }
        .buttonStyle(.borderless).help("Copy")
    }
}

private struct FlowChips: View {
    let items: [String]
    let tap: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items, id: \.self) { s in
                Button(s) { tap(s) }.buttonStyle(.bordered).controlSize(.small)
            }
        }
    }
}

// MARK: - Markdown

/// Enough Markdown for Claude's output: headings, bullets, checkboxes, rules and inline styles.
struct MarkdownText: View {
    let text: String

    private enum Block { case heading(String, Int), bullet(String, Int), check(String, Bool, Int), para(String), rule }

    private var blocks: [Block] {
        text.components(separatedBy: "\n").compactMap { raw in
            let indent = raw.prefix { $0 == " " }.count / 2
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.isEmpty { return nil }
            if l == "---" || l == "***" { return .rule }
            if l.hasPrefix("#") {
                let level = l.prefix { $0 == "#" }.count
                return .heading(l.dropFirst(level).trimmingCharacters(in: .whitespaces), level)
            }
            for (p, done) in [("- [ ] ", false), ("- [x] ", true), ("- [X] ", true), ("* [ ] ", false)] where l.hasPrefix(p) {
                return .check(String(l.dropFirst(p.count)), done, indent)
            }
            if l.hasPrefix("- ") || l.hasPrefix("* ") || l.hasPrefix("• ") { return .bullet(String(l.dropFirst(2)), indent) }
            return .para(l)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in
                switch b {
                case let .heading(s, level):
                    inline(s).font(level <= 1 ? .title3.bold() : .headline).padding(.top, 6)
                case let .bullet(s, indent):
                    HStack(alignment: .firstTextBaseline, spacing: 6) { Text("•").foregroundStyle(.secondary); inline(s) }
                        .padding(.leading, CGFloat(indent) * 16)
                case let .check(s, done, indent):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: done ? "checkmark.square" : "square").foregroundStyle(.secondary).font(.callout)
                        inline(s)
                    }
                    .padding(.leading, CGFloat(indent) * 16)
                case let .para(s):
                    inline(s)
                case .rule:
                    Divider()
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inline(_ s: String) -> Text {
        if let a = try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return Text(a)
        }
        return Text(s)
    }
}
