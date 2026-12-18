import AppKit
import PlaudInsights
import PlaudKit
import SwiftUI
import UniformTypeIdentifiers

struct RecordingView: View {
    let item: RecordingStore.Item
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var ai: InsightsController
    @EnvironmentObject var tx: TranscriptionController

    var body: some View {
        let _ = (ai.revision, tx.revision)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Group {
                    if app.chatShown.contains(item.session) { ChatView(item: item) } else { NotesColumn(item: item) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Rectangle().fill(OP.line).frame(width: 1)
                TranscriptColumn(item: item).frame(width: 370)
            }
            PlayerBar(item: item)
        }
        .onAppear { Analytics.screen("recording") }
    }
}

// MARK: header

struct RecordingHeader: View {
    let item: RecordingStore.Item
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var ai: InsightsController
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if app.renaming == item.session {
                TextField("", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.sf(28, .bold)).tracking(-0.3)
                    .focused($focused)
                    .padding(.horizontal, 8).frame(height: 42)
                    .background(RoundedRectangle(cornerRadius: 8).fill(OP.field))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(OP.ink, lineWidth: 1.5))
                    .padding(.horizontal, -8)
                    .onSubmit { ai.rename(item, draft); app.renaming = nil; Analytics.track("recording_renamed") }
                    .onExitCommand { app.renaming = nil }
                    .onAppear { draft = Library.title(item); focused = true }
                Text("Return saves · Esc cancels").t(13, OP.mid)
            } else {
                Button { app.renaming = item.session } label: {
                    Text(Library.title(item)).font(.sf(28, .bold)).tracking(-0.3).foregroundStyle(OP.ink)
                        .lineSpacing(2).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
                .help("Click to rename")
                Text("\(item.started.formatted(.dateTime.weekday(.wide).day().month(.wide))), \(item.started.formatted(date: .omitted, time: .shortened)) · \(item.duration)").t(13, OP.mid)
            }
        }
    }
}

// MARK: notes column

struct NotesColumn: View {
    let item: RecordingStore.Item
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var ai: InsightsController
    @EnvironmentObject var tx: TranscriptionController
    @AppStorage("ai.cardHidden") private var cardHidden = false

    private var notesJob: InsightsController.Job { .rec(item.session, "notes") }

    var body: some View {
        let ins = ai.insights(item)
        VStack(alignment: .leading, spacing: 26) {
            RecordingHeader(item: item)
            if !(ins.chat ?? []).isEmpty || ai.isRunning(.rec(item.session, "chat")) { NotesChatSwitch(item: item, chat: false) }
            ScrollView {
                VStack(alignment: .leading, spacing: 26) { notes(ins) }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.top)
            .id(ins.notes?.created)
            .scrollIndicators(.never)
            if item.hasTranscript { AskBox(item: item) }
        }
        .padding(.horizontal, 40).padding(.top, 40).padding(.bottom, 24)
    }

    @ViewBuilder private func notes(_ ins: Insights) -> some View {
        if !item.hasTranscript {
            if tx.failed[item.session] != nil {
                Text("There are no notes yet because this recording has no transcript.").t(15, OP.mid, lh: 24)
            } else {
                Text("Your notes will appear here when the transcript is done. You can listen now.").t(15, OP.mid, lh: 24)
            }
        } else if let n = ins.notes, !ai.isRunning(notesJob) {
            NotesBody(item: item, notes: n)
        } else {
            if let ex = ins.excerpt ?? ins.notes?.summary { Text(ex).t(15, OP.ink, lh: 24).fixedSize(horizontal: false, vertical: true) }
            if ai.isRunning(notesJob) {
                HStack(spacing: 10) {
                    Image(systemName: "ellipsis").font(.system(size: 16)).foregroundStyle(OP.mid)
                    Text("Claude is reading the transcript…").t(14, OP.mid)
                    Spacer()
                    Button("Stop") { ai.cancel(notesJob) }.buttonStyle(.np)
                }
                VStack(alignment: .leading, spacing: 14) {
                    ForEach([120, 420, 360, 390], id: \.self) { w in
                        RoundedRectangle(cornerRadius: 4).fill(OP.line).frame(maxWidth: CGFloat(w), minHeight: w == 120 ? 12 : 10, maxHeight: w == 120 ? 12 : 10)
                    }
                }
            } else if let e = ai.errors[notesJob] {
                let x = InsightsController.explain(e)
                Card {
                    HStack(spacing: 9) {
                        Image(systemName: "exclamationmark.triangle").font(.system(size: 16)).foregroundStyle(OP.warn)
                        Text(x.title).t(15, OP.ink, .semibold)
                    }
                    Text(x.body).t(13, OP.mid, lh: 19).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button("Try Again") { ai.writeNotes(item) }.buttonStyle(.npPrimary)
                        Button("AI Settings…") { app.openSettings(.ai) }.buttonStyle(.np)
                    }
                }
            } else if !ai.claudeReady {
                if !cardHidden {
                    Card {
                        Text("Get decisions, to-dos and answers").t(15, OP.ink, .semibold)
                        Text("Use the Claude plan you already pay for, or your own API key. Only the transcript text is sent, never the audio.").t(13, OP.mid, lh: 19).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button("Set Up AI…") { app.openSettings(.ai); Analytics.track("ai_setup_opened", ["from": "card"]) }.buttonStyle(.npPrimary)
                            Button("Not Now") { cardHidden = true }.buttonStyle(.np)
                        }
                    }
                }
            } else {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Write notes for this recording?").t(14, OP.ink, .semibold)
                        Text("Claude reads the transcript and lists decisions and to-dos.").t(13, OP.mid)
                    }
                    Spacer()
                    Button("Write Notes") { ai.writeNotes(item); Analytics.track("notes_requested") }.buttonStyle(.npPrimary)
                }
                .padding(18)
                .background(RoundedRectangle(cornerRadius: 12).fill(OP.side))
            }
        }
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(OP.side))
    }
}

struct NotesBody: View {
    let item: RecordingStore.Item
    let notes: RecordingNotes
    @EnvironmentObject var ai: InsightsController
    @EnvironmentObject var app: AppModel

    var body: some View {
        if !notes.summary.isEmpty { Text(notes.summary).t(15, OP.ink, lh: 24).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
        if !notes.decisions.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Decisions").t(14, OP.ink, .semibold)
                ForEach(notes.decisions) { p in
                    HStack(alignment: .top, spacing: 10) {
                        Circle().fill(OP.mid).frame(width: 5, height: 5).padding(.top, 8.5)
                        Text(p.text).t(14, OP.ink, lh: 22).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                        if let at = p.at { Stamp(seconds: at) { app.open(item.session, at: at) } }
                    }
                }
            }
        }
        if !notes.actions.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Action items").t(14, OP.ink, .semibold)
                ForEach(notes.actions) { p in
                    HStack(alignment: .top, spacing: 10) {
                        Button { ai.toggleAction(item, p.id) } label: { Tick(done: p.done) }.buttonStyle(.plain).padding(.top, 3)
                        Text(p.text).t(14, p.done ? OP.mid : OP.ink, lh: 22).strikethrough(p.done, color: OP.mid)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if let at = p.at { Stamp(seconds: at) { app.open(item.session, at: at) } }
                    }
                }
            }
        }
        HStack(spacing: 12) {
            Text("Written by Claude from the transcript").t(12, OP.mid)
            Spacer()
            IconButton(symbol: "doc.on.doc", size: 13, box: 24, help: "Copy notes") { Clip.copy(Export.markdownNotes(item)) }
            IconButton(symbol: "arrow.clockwise", size: 13, box: 24, help: "Write again") { ai.writeNotes(item) }
        }
    }
}

// MARK: transcript column

struct TranscriptColumn: View {
    let item: RecordingStore.Item
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var tx: TranscriptionController
    @EnvironmentObject var player: Player

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                Text("Transcript").t(13, OP.ink, .semibold)
                Spacer()
                if item.hasTranscript {
                    IconButton(symbol: "doc.on.doc", size: 14, box: 24, help: "Copy transcript") {
                        Clip.copy(Export.plain(item)); Analytics.track("transcript_copied")
                    }
                    IconButton(symbol: "square.and.arrow.up", size: 15, box: 24, help: "Export…") { app.exporting = item.session }
                }
                Menu { RecordingMenu(item: item) } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 15)).foregroundStyle(OP.mid)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("More")
            }
            .padding(.horizontal, 10).frame(height: 28)
            body(for: item)
        }
        .padding(.horizontal, 14).padding(.top, 16)
    }

    @ViewBuilder private func body(for item: RecordingStore.Item) -> some View {
        if let t = item.transcript {
            if t.isEmpty {
                CenterMessage(icon: "waveform", title: "No speech found", message: "The pin didn’t pick up anyone talking in this recording.") { EmptyView() }
            } else {
                Lines(item: item, segments: t.segments.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty })
            }
        } else if let why = tx.failed[item.session] {
            CenterMessage(icon: "exclamationmark.triangle", iconColor: OP.bad, title: "Couldn’t transcribe this", message: why) {
                Button("Change Model") { app.openSettings(.transcription) }.buttonStyle(.np)
                Button("Try Again") { tx.enqueue([item]) }.buttonStyle(.npPrimary)
            }
        } else if tx.current == item.session || tx.isQueued(item) {
            VStack(alignment: .leading, spacing: 10) {
                Bar(value: tx.current == item.session ? tx.currentProgress : 0)
                Text(tx.current == item.session
                     ? "\(Int((tx.currentProgress ?? 0) * 100))% done. This happens on your Mac and works offline."
                     : "Waiting for the recording before it. This happens on your Mac and works offline.").t(13, OP.mid, lh: 19)
            }
            .padding(.horizontal, 10)
            Spacer()
        } else if tx.activeModel == nil {
            CenterMessage(icon: "text.bubble", title: "No speech model yet", message: "Download one in Settings to turn recordings into text on this Mac.") {
                Button("Open Settings") { app.openSettings(.transcription) }.buttonStyle(.npPrimary)
            }
        } else {
            CenterMessage(icon: "text.bubble", title: "Not transcribed yet", message: "Turn this recording into text on your Mac. It works offline.") {
                Button("Transcribe") { tx.enqueue([item]) }.buttonStyle(.npPrimary)
            }
        }
    }
}

struct Lines: View {
    let item: RecordingStore.Item
    let segments: [Transcript.Segment]
    @EnvironmentObject var player: Player
    @EnvironmentObject var app: AppModel

    private var current: Int? {
        guard player.session == item.session, player.time > 0 || player.playing else { return nil }
        return segments.lastIndex { $0.start <= player.time + 0.05 }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { i, s in
                        Line(time: s.start, text: s.text.trimmingCharacters(in: .whitespaces), on: i == current) {
                            app.open(item.session, at: s.start)
                        }
                        .id(i)
                    }
                }
                .padding(.bottom, 16)
            }
            .scrollIndicators(.automatic)
            .onChange(of: current) { _, c in
                guard let c, player.playing else { return }
                withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(c, anchor: .center) }
            }
            .onChange(of: app.reveal) { _, t in
                guard let t, let i = segments.lastIndex(where: { $0.start <= t + 0.05 }) else { return }
                withAnimation { proxy.scrollTo(i, anchor: .center) }
                app.reveal = nil
            }
            .onAppear {
                if let t = app.reveal, let i = segments.lastIndex(where: { $0.start <= t + 0.05 }) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { proxy.scrollTo(i, anchor: .center) }
                    app.reveal = nil
                }
            }
        }
    }

    struct Line: View {
        let time: Double
        let text: String
        let on: Bool
        let action: () -> Void
        @State private var hover = false
        var body: some View {
            HStack(alignment: .top, spacing: 12) {
                Text(Stamp.clock(time)).font(.sf(11)).monospacedDigit().foregroundStyle(on ? OP.markInk : OP.mid)
                    .frame(width: 36, alignment: .leading).padding(.top, 2)
                Text(text).t(13, on ? OP.markInk : OP.ink, lh: 20).frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8).fill(on ? OP.mark : hover ? OP.side : .clear))
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .onHover { hover = $0 }
        }
    }
}

// MARK: menu, export, delete

struct RecordingMenu: View {
    let item: RecordingStore.Item
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var tx: TranscriptionController
    @EnvironmentObject var ai: InsightsController

    var body: some View {
        Button { app.selected = item.session; app.place = .recordings; app.renaming = item.session } label: { Label("Rename…", systemImage: "pencil") }
        Button { app.exporting = item.session } label: { Label("Export Transcript…", systemImage: "square.and.arrow.up") }
            .keyboardShortcut("e", modifiers: [.command, .shift]).disabled(!item.hasTranscript)
        Button { Export.saveAudio(item) } label: { Label("Export Audio…", systemImage: "waveform") }.disabled(item.playableURL == nil)
        Button { NSWorkspace.shared.activateFileViewerSelecting([item.playableURL ?? item.folder]) } label: { Label("Show in Finder", systemImage: "folder") }
            .keyboardShortcut("r", modifiers: [.command, .shift])
        Divider()
        Button { tx.retranscribe(item); Analytics.track("retranscribe") } label: { Label("Transcribe Again", systemImage: "arrow.clockwise") }
            .disabled(tx.activeModel == nil || tx.current == item.session)
        Menu {
            Button("Same as Settings") { ai.setLanguage(item, nil); tx.retranscribe(item) }
            Divider()
            ForEach(TranscriptionController.languages.filter { !$0.code.isEmpty }, id: \.code) { l in
                Button(l.name) { ai.setLanguage(item, l.code); tx.retranscribe(item) }
            }
        } label: { Label("Change Language", systemImage: "globe") }
            .disabled(tx.activeModel == nil)
        Divider()
        Button(role: .destructive) { app.confirmDelete = item.session } label: { Label("Delete from Mac…", systemImage: "trash") }
            .keyboardShortcut(.delete, modifiers: .command)
    }
}

struct DeleteAlert: View {
    let item: RecordingStore.Item
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var sync: SyncController

    var body: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea().onTapGesture { app.confirmDelete = nil }
            VStack(spacing: 12) {
                Image(systemName: "trash").font(.system(size: 26)).foregroundStyle(OP.ink)
                Text("Delete “\(Library.title(item))”?").t(15, OP.ink, .semibold).multilineTextAlignment(.center)
                Text("The audio, transcript and notes move to the Trash on this Mac. The copy on your pin stays.").t(13, OP.mid, lh: 19).multilineTextAlignment(.center)
                HStack(spacing: 8) {
                    Button("Cancel") { app.confirmDelete = nil }.buttonStyle(.np).keyboardShortcut(.cancelAction)
                    Button("Move to Trash") {
                        if Player.shared.session == item.session { Player.shared.stop() }
                        sync.trash(item)
                        app.confirmDelete = nil
                        Analytics.track("recording_deleted")
                    }.buttonStyle(.npPrimary).keyboardShortcut(.defaultAction)
                }
                .padding(.top, 4)
            }
            .padding(22)
            .frame(width: 320)
            .background(RoundedRectangle(cornerRadius: 14).fill(OP.paper).shadow(color: .black.opacity(0.3), radius: 30, y: 20))
        }
    }
}

struct ExportSheet: View {
    let item: RecordingStore.Item
    @Environment(\.dismiss) private var dismiss
    @State private var format = Export.Format.markdown

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Export “\(Library.title(item))”").t(16, OP.ink, .semibold)
            VStack(spacing: 8) {
                ForEach(Export.Format.allCases) { f in
                    Button { format = f } label: {
                        HStack(spacing: 11) {
                            Circle().strokeBorder(format == f ? OP.ink : OP.mid, lineWidth: format == f ? 5 : 1.25).frame(width: 15, height: 15)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(f.title).t(13, OP.ink, .medium)
                                Text(f.detail).t(12, OP.mid)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 9).fill(OP.field))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(format == f ? OP.ink : OP.line, lineWidth: format == f ? 1.5 : 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.np).keyboardShortcut(.cancelAction)
                Button("Export…") {
                    dismiss()
                    DispatchQueue.main.async { Export.save(item, format) }
                }.buttonStyle(.npPrimary).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 400)
        .background(OP.paper)
        .focusEffectDisabled()
    }
}

enum Clip {
    static func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}

@MainActor
enum Export {
    enum Format: String, CaseIterable, Identifiable {
        case markdown, text, srt
        var id: String { rawValue }
        var title: String { self == .markdown ? "Markdown" : self == .text ? "Plain text" : "Subtitles (SRT)" }
        var detail: String { self == .markdown ? "Notes and transcript, for Obsidian or Notion" : self == .text ? "Transcript only" : "Transcript with times" }
        var ext: String { self == .markdown ? "md" : self == .text ? "txt" : "srt" }
    }

    static func plain(_ item: RecordingStore.Item) -> String {
        guard let t = item.transcript else { return "" }
        return t.segments.filter { !$0.text.isEmpty }.map { "[\(Stamp.clock($0.start))] \($0.text.trimmingCharacters(in: .whitespaces))" }.joined(separator: "\n")
    }

    static func markdownNotes(_ item: RecordingStore.Item) -> String {
        guard let n = item.insights.notes else { return "" }
        var s = n.summary + "\n"
        if !n.decisions.isEmpty { s += "\n## Decisions\n" + n.decisions.map { "- \($0.text)\($0.at.map { " (\(Stamp.clock($0)))" } ?? "")" }.joined(separator: "\n") + "\n" }
        if !n.actions.isEmpty { s += "\n## Action items\n" + n.actions.map { "- [\($0.done ? "x" : " ")] \($0.text)\($0.at.map { " (\(Stamp.clock($0)))" } ?? "")" }.joined(separator: "\n") + "\n" }
        return s
    }

    static func markdown(_ item: RecordingStore.Item) -> String {
        var s = "# \(Library.title(item))\n\n\(Library.longDate(item.started)) · \(item.duration)\n\n"
        let notes = markdownNotes(item)
        if !notes.isEmpty { s += notes + "\n" }
        s += "## Transcript\n\n" + plain(item) + "\n"
        return s
    }

    static func srt(_ item: RecordingStore.Item) -> String {
        guard let t = item.transcript else { return "" }
        func ts(_ x: Double) -> String {
            let ms = Int((x * 1000).rounded()); return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60000 % 60, ms / 1000 % 60, ms % 1000)
        }
        return t.segments.filter { !$0.text.isEmpty }.enumerated().map { i, s in
            "\(i + 1)\n\(ts(s.start)) --> \(ts(s.end))\n\(s.text.trimmingCharacters(in: .whitespaces))\n"
        }.joined(separator: "\n")
    }

    static func save(_ item: RecordingStore.Item, _ f: Format) {
        let p = NSSavePanel()
        p.nameFieldStringValue = "\(safe(Library.title(item))).\(f.ext)"
        p.allowedContentTypes = [UTType(filenameExtension: f.ext) ?? .plainText]
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let url = p.url else { return }
        let text = f == .markdown ? markdown(item) : f == .text ? plain(item) : srt(item)
        try? text.write(to: url, atomically: true, encoding: .utf8)
        Analytics.track("exported", ["format": f.rawValue])
    }

    static func saveAudio(_ item: RecordingStore.Item) {
        guard let src = item.oggURL ?? item.playableURL else { return }
        let p = NSSavePanel()
        p.nameFieldStringValue = "\(safe(Library.title(item))).\(src.pathExtension)"
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let url = p.url else { return }
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.copyItem(at: src, to: url)
        Analytics.track("exported", ["format": "audio"])
    }

    static func safe(_ s: String) -> String { s.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") }
}
