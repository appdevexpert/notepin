import AppKit
import PlaudInsights
import PlaudKit
import SwiftUI

/// Notes | Chat segmented switch (p3, rounded 9), with Clear Chat on the right in chat.
struct NotesChatSwitch: View {
    let item: RecordingStore.Item
    let chat: Bool
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var ai: InsightsController
    @Binding var confirmClear: Bool

    init(item: RecordingStore.Item, chat: Bool, confirmClear: Binding<Bool> = .constant(false)) {
        self.item = item; self.chat = chat; _confirmClear = confirmClear
    }

    var body: some View {
        let n = ai.chat(item).filter { $0.role == .user }.count
        HStack {
            HStack(spacing: 2) {
                seg("Notes", nil, on: !chat) { app.showChat(item.session, false) }
                seg("Chat", n > 0 ? "\(n)" : nil, on: chat) { app.showChat(item.session, true) }
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 9).fill(OP.side))
            Spacer()
            if chat && n > 0 {
                Button { confirmClear = true } label: { Text("Clear Chat").t(13, OP.mid) }.buttonStyle(.plain)
            }
        }
    }

    private func seg(_ t: String, _ count: String?, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(t).t(13, on ? OP.ink : OP.mid, on ? .semibold : .regular)
                if let count { Text(count).t(12, OP.mid) }
            }
            .padding(.horizontal, 13).frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 7).fill(on ? OP.field : OP.side))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(on ? OP.fieldLine : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ChatView: View {
    let item: RecordingStore.Item
    @EnvironmentObject var ai: InsightsController
    @EnvironmentObject var app: AppModel
    @State private var confirmClear = false

    private var job: InsightsController.Job { .rec(item.session, "chat") }

    var body: some View {
        let msgs = ai.chat(item)
        VStack(alignment: .leading, spacing: 20) {
            RecordingHeader(item: item)
            NotesChatSwitch(item: item, chat: true, confirmClear: $confirmClear)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        ForEach(msgs) { m in
                            Group {
                                if m.role == .user { Question(text: m.text) }
                                else { Answer(item: item, message: m, last: m.id == msgs.last?.id) }
                            }
                            .id(m.id)
                        }
                        if let live = ai.running[job] {
                            if live.isEmpty {
                                HStack(spacing: 9) {
                                    Image(systemName: "ellipsis").font(.system(size: 15)).foregroundStyle(OP.mid)
                                    Text("Claude is reading the transcript…").t(14, OP.mid)
                                }
                            } else {
                                AnswerBody(item: item, text: live)
                            }
                        } else if let e = ai.errors[job] {
                            let x = InsightsController.explain(e)
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 9) {
                                    Image(systemName: "exclamationmark.triangle").font(.system(size: 15)).foregroundStyle(OP.warn)
                                    Text(x.title).t(14, OP.ink, .semibold)
                                }
                                Text(x.title == "You’re offline" ? "Claude needs the internet to answer. Your question is kept." : x.body)
                                    .t(13, OP.mid, lh: 19).fixedSize(horizontal: false, vertical: true)
                                HStack(spacing: 8) {
                                    Button("Try Again") { retry() }.buttonStyle(.npPrimary)
                                    if x.title != "You’re offline" { Button("AI Settings…") { app.openSettings(.ai) }.buttonStyle(.np) }
                                }
                            }
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 12).fill(OP.side))
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never)
                .onAppear { proxy.scrollTo("end", anchor: .bottom) }
                .onChange(of: msgs.count) { _, _ in withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
                .onChange(of: ai.running[job]) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            }
            AskBox(item: item, placeholder: msgs.isEmpty ? "Ask about this recording" : "Ask a follow-up")
        }
        .padding(.horizontal, 40).padding(.top, 40).padding(.bottom, 24)
        .overlay {
            if confirmClear {
                ZStack {
                    Color.black.opacity(0.25).ignoresSafeArea().onTapGesture { confirmClear = false }
                    VStack(spacing: 12) {
                        Image(systemName: "text.bubble").font(.system(size: 26)).foregroundStyle(OP.ink)
                        Text("Clear this chat?").t(15, OP.ink, .semibold)
                        Text("The questions and answers will be removed. The notes and transcript stay.").t(13, OP.mid, lh: 19).multilineTextAlignment(.center)
                        HStack(spacing: 8) {
                            Button("Cancel") { confirmClear = false }.buttonStyle(.np).keyboardShortcut(.cancelAction)
                            Button("Clear Chat") {
                                ai.clearChat(item); confirmClear = false; app.showChat(item.session, false)
                                Analytics.track("chat_cleared")
                            }.buttonStyle(.npPrimary).keyboardShortcut(.defaultAction)
                        }.padding(.top, 4)
                    }
                    .padding(22).frame(width: 320)
                    .background(RoundedRectangle(cornerRadius: 14).fill(OP.paper).shadow(color: .black.opacity(0.3), radius: 30, y: 20))
                }
            }
        }
    }

    /// Ask the last question again (after an error). The question is already saved.
    private func retry() {
        var msgs = ai.chat(item)
        guard let last = msgs.last, last.role == .user else { return }
        msgs.removeLast()
        var ins = item.insights
        ins.chat = msgs
        try? ins.save(folder: item.folder, session: item.session)
        ai.clearError(job)
        ai.send(last.text, item)
    }
}

private struct Question: View {
    let text: String
    var body: some View {
        HStack {
            Spacer(minLength: 60)
            Text(text).t(14, OP.ink, lh: 21).textSelection(.enabled)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 14).fill(OP.hover))
        }
    }
}

private struct Answer: View {
    let item: RecordingStore.Item
    let message: ChatMessage
    let last: Bool
    @EnvironmentObject var ai: InsightsController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !message.text.isEmpty { AnswerBody(item: item, text: message.text) }
            if message.stopped == true { Text("Stopped").t(12, OP.mid) }
            HStack(spacing: 4) {
                IconButton(symbol: "doc.on.doc", size: 13, box: 24, help: "Copy answer") {
                    Clip.copy(AnswerBody.plain(message.text))
                }
                if last {
                    IconButton(symbol: "arrow.clockwise", size: 13, box: 24, help: "Ask again") { askAgain() }
                }
            }
            .padding(.leading, -6)
        }
    }

    private func askAgain() {
        var msgs = ai.chat(item)
        guard msgs.last?.role == .assistant else { return }
        msgs.removeLast()
        guard let q = msgs.last, q.role == .user else { return }
        msgs.removeLast()
        var ins = item.insights
        ins.chat = msgs
        try? ins.save(folder: item.folder, session: item.session)
        ai.send(q.text, item)
    }
}

/// Claude's reply: paragraphs and "- " points, with [m:ss] citations turned into yellow time links.
struct AnswerBody: View {
    let item: RecordingStore.Item
    let text: String
    @EnvironmentObject var app: AppModel

    private static let cite = try! NSRegularExpression(pattern: #"\[(\d{1,2}:\d{2}(?::\d{2})?)\]"#)

    struct Line: Identifiable { let id: Int; let point: Bool; let text: String; let at: Double?; var heading = false }

    static func seconds(_ s: String) -> Double? {
        let p = s.split(separator: ":").compactMap { Double($0) }
        return p.count == 2 ? p[0] * 60 + p[1] : p.count == 3 ? p[0] * 3600 + p[1] * 60 + p[2] : nil
    }

    static func parse(_ text: String) -> [Line] {
        var out: [Line] = []
        for (i, raw) in text.components(separatedBy: "\n").enumerated() {
            var t = raw.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { continue }
            var point = false
            var heading = false
            if t.hasPrefix("#") { heading = true; t = t.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces) }
            if t.hasPrefix("**") && t.hasSuffix("**") && t.count > 4 && !t.dropFirst(2).dropLast(2).contains("**") { heading = true }
            for p in ["- ", "* ", "• "] where t.hasPrefix(p) { point = true; t = String(t.dropFirst(2)) }
            if let m = t.range(of: #"^\d+\. "#, options: .regularExpression) { point = true; t.removeSubrange(m) }
            let ns = t as NSString
            let hits = cite.matches(in: t, range: NSRange(location: 0, length: ns.length))
            let at = hits.first.flatMap { seconds(ns.substring(with: $0.range(at: 1))) }
            let clean = cite.stringByReplacingMatches(in: t, range: NSRange(location: 0, length: ns.length), withTemplate: "")
                .replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "  ", with: " ")
                .replacingOccurrences(of: #"\s*[–—-]\s*([.,;:]|$)"#, with: "$1", options: .regularExpression)
                .replacingOccurrences(of: #"\(\s*\)"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\s+([.,;:!?])"#, with: "$1", options: .regularExpression)
                .replacingOccurrences(of: #"\s*\[[^\]]{0,8}$"#, with: "", options: .regularExpression) // half-written [m:ss when stopped or streaming
                .trimmingCharacters(in: .whitespaces)
            if !point && clean.hasSuffix(":") && clean.count < 60 { heading = true }
            out.append(Line(id: i, point: point, text: clean, at: at, heading: heading))
        }
        return out
    }

    static func plain(_ text: String) -> String {
        parse(text).map { ($0.point ? "• " : "") + $0.text + ($0.at.map { " (\(Stamp.clock($0)))" } ?? "") }.joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Self.parse(text)) { l in
                HStack(alignment: .top, spacing: 10) {
                    if l.point { Circle().fill(OP.mid).frame(width: 5, height: 5).padding(.top, 8.5) }
                    Text(l.text).t(14, OP.ink, l.heading ? .semibold : .regular, lh: 22).frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    if let at = l.at { Stamp(seconds: at) { app.open(item.session, at: at) } }
                }
            }
        }
    }
}

// MARK: ask box

struct AskBox: View {
    let item: RecordingStore.Item
    var placeholder = "Ask about this recording"
    @EnvironmentObject var ai: InsightsController
    @EnvironmentObject var app: AppModel
    @State private var text = ""
    @State private var fieldID = 0
    @State private var showSetup = false
    @State private var dismissedSuggestions = false
    @FocusState private var focused: Bool

    private var running: Bool { ai.isRunning(.rec(item.session, "chat")) }
    static let suggestions = ["What did I promise to do?", "What was left undecided?", "Write a follow-up email"]

    /// Typed questions wait here while AI is being set up.
    static var pending: [UInt32: String] = [:]

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(placeholder, text: $text, axis: .vertical).textContentType(nil)
                .textFieldStyle(.plain).font(.sf(14)).lineLimit(1...6).focused($focused).id(fieldID)
                .onKeyPress(.return, phases: .down) { press in
                    if press.modifiers.contains(.shift) { text += "\n"; return .handled }
                    submit(); return .handled
                }
                .onKeyPress(.escape) {
                    if showSetup || showSuggestions { showSetup = false; dismissedSuggestions = true; return .handled }
                    return .ignored
                }
                .padding(.vertical, 11)
            if running {
                Button { ai.stopChat(item) } label: {
                    Image(systemName: "stop.circle.fill").font(.system(size: 20)).foregroundStyle(OP.ink)
                }.buttonStyle(.plain).padding(.bottom, 10).help("Stop")
            } else {
                Button { submit() } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 20)).foregroundStyle(text.isEmpty ? OP.wave : OP.ink)
                }.buttonStyle(.plain).disabled(text.isEmpty).padding(.bottom, 10).help("Send (Return)")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 42)
        .background(RoundedRectangle(cornerRadius: 12).fill(OP.field))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(focused ? OP.ink : OP.fieldLine, lineWidth: focused ? 1.5 : 1))
        .overlay(alignment: .bottomLeading) {
            Group {
                if showSetup { setupCard } else if showSuggestions { suggestionBox }
            }
            .alignmentGuide(.bottom) { $0[.bottom] + 50 }
        }
        .onChange(of: focused) { _, f in if f { dismissedSuggestions = false } }
        .onChange(of: text) { _, _ in if showSetup && ai.claudeReady { showSetup = false } }
        .onAppear {
            if let p = AskBox.pending[item.session] { text = p; if ai.claudeReady { AskBox.pending[item.session] = nil } }
        }
    }

    private var showSuggestions: Bool { focused && text.isEmpty && !dismissedSuggestions && ai.chat(item).isEmpty && !running }

    private var suggestionBox: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Try asking").t(11, OP.mid, .semibold).padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 4)
            ForEach(Self.suggestions, id: \.self) { s in
                SuggestionRow(text: s) { text = s; submit() }
            }
        }
        .padding(6)
        .frame(width: 484, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(OP.field).shadow(color: .black.opacity(0.15), radius: 15, y: 10))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(OP.line))
    }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Set up AI to ask questions").t(14, OP.ink, .semibold)
            Text("Use the Claude plan you already pay for, or an API key. Only the transcript text is sent, never the audio.").t(13, OP.mid, lh: 19)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Set Up AI…") { AskBox.pending[item.session] = text; showSetup = false; app.openSettings(.ai); Analytics.track("ai_setup_opened", ["from": "ask"]) }.buttonStyle(.npPrimary)
                Button("Not Now") { showSetup = false }.buttonStyle(.np)
            }
        }
        .padding(18)
        .frame(width: 484, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(OP.field).shadow(color: .black.opacity(0.15), radius: 15, y: 10))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(OP.line))
    }

    private func submit() {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !running else { return }
        guard ai.claudeReady else { showSetup = true; return }
        app.showChat(item.session, true)
        let followUp = !ai.chat(item).isEmpty
        ai.send(q, item)
        // A focused vertical TextField ignores a cleared binding, so rebuild it empty and keep focus.
        text = ""
        fieldID &+= 1
        DispatchQueue.main.async { focused = true }
        Analytics.track("question_asked", ["follow_up": followUp])
    }
}

private struct SuggestionRow: View {
    let text: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "text.bubble").font(.system(size: 13)).foregroundStyle(OP.mid)
                Text(text).t(13, OP.ink)
                Spacer()
            }
            .padding(.horizontal, 12).frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 7).fill(hover ? OP.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}
