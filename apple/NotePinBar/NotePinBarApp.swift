import AppKit
import PlaudInsights
import PlaudKit
import SwiftUI

@main
struct NotePinBarApp: App {
    @StateObject private var sync = SyncController.shared
    @StateObject private var tx = TranscriptionController.shared
    @StateObject private var ai = InsightsController.shared

    var body: some Scene {
        MenuBarExtra {
            MenuPanel().environmentObject(sync).environmentObject(tx).environmentObject(ai)
        } label: {
            Image(systemName: sync.busy ? "arrow.triangle.2.circlepath.circle.fill"
                  : sync.lastError != nil ? "exclamationmark.circle"
                  : tx.busy ? "text.bubble.fill" : "waveform.circle")
        }
        .menuBarExtraStyle(.window)

        Window("Transcription", id: "transcription") {
            TranscriptionSettingsView()
                .environmentObject(sync).environmentObject(tx)
                .frame(width: 480, height: 560)
        }
        .windowResizability(.contentSize)

        WindowGroup("Transcript", id: "transcript", for: UInt32.self) { $session in
            TranscriptWindow(session: session)
                .environmentObject(sync).environmentObject(tx).environmentObject(ai)
                .frame(minWidth: 560, minHeight: 480)
        }

        Window("Titles & Claude", id: "ai") {
            AISettingsView()
                .environmentObject(sync).environmentObject(ai)
                .frame(width: 500, height: 620)
        }
        .windowResizability(.contentSize)

        Window("Daily Digest", id: "digest") {
            DigestWindow()
                .environmentObject(sync).environmentObject(ai)
                .frame(minWidth: 720, minHeight: 520)
        }

        Window("NotePin Log", id: "log") {
            LogView()
                .environmentObject(sync)
                .frame(minWidth: 640, minHeight: 360)
                .toolbar {
                    Button("Reveal Log File") { NSWorkspace.shared.activateFileViewerSelecting([sync.logURL]) }
                }
        }
    }
}

struct MenuPanel: View {
    @EnvironmentObject var sync: SyncController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "waveform.circle.fill").font(.largeTitle).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("NotePin").font(.headline)
                    HStack(spacing: 6) {
                        Text(sync.keys.map { "Pin \($0.maskedSerial)" } ?? "No keys imported")
                            .foregroundStyle(.secondary)
                        if let b = sync.battery, sync.keys != nil { BatteryBadge(battery: b, at: sync.batteryAt) }
                    }
                    .font(.caption)
                }
                Spacer()
                Button {
                    sync.syncNow()
                } label: {
                    Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.borderedProminent)
                .disabled(sync.busy || sync.keys == nil)
                .keyboardShortcut("s")
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(sync.keys == nil ? "Import notepin-keys.json to start." : sync.status).font(.callout)
                if let p = sync.progress {
                    ProgressView(value: p)
                } else if sync.busy {
                    ProgressView().controlSize(.small)
                }
                if let e = sync.lastError {
                    Text(e).font(.caption).foregroundStyle(.red).textSelection(.enabled).lineLimit(5)
                }
            }

            Toggle("Sync automatically every 15 minutes", isOn: $sync.autoSync)
                .disabled(sync.keys == nil)
                .font(.callout)

            TranscriptionStrip()
            ClaudeStrip()

            Divider()

            Text("Recent recordings").font(.caption).foregroundStyle(.secondary)
            if sync.items.isEmpty {
                Text("None yet").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(sync.items.prefix(8)) { item in
                RecordingRow(item: item)
            }
            if sync.items.count > 8 {
                Text("+ \(sync.items.count - 8) more in the folder").font(.caption).foregroundStyle(.secondary)
            }

            Divider()

            HStack {
                Button("Open Folder") {
                    try? FileManager.default.createDirectory(at: sync.folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(sync.folder)
                }
                Button("Change…") { chooseFolder() }
                Spacer()
                Button("Log") {
                    NSApp.activate()
                    openWindow(id: "log")
                }
            }
            HStack {
                Button(sync.keys == nil ? "Import Keys…" : "Replace Keys…") { importKeys() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
        }
        .padding(14)
        .frame(width: 360)
        .onAppear { sync.reloadItems(); InsightsController.shared.backfillTitles() }
    }

    private func importKeys() {
        NSApp.activate()
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        p.message = "Choose notepin-keys.json (made by scripts/export_keys.py)"
        if p.runModal() == .OK, let url = p.url {
            let msg = sync.importKeys(from: url)
            let a = NSAlert()
            a.messageText = msg
            a.runModal()
        }
    }

    private func chooseFolder() {
        NSApp.activate()
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        p.canCreateDirectories = true
        p.directoryURL = sync.folder
        p.message = "Where should NotePin recordings be saved?"
        if p.runModal() == .OK, let url = p.url { sync.setFolder(url) }
    }
}

struct RecordingRow: View {
    @EnvironmentObject var tx: TranscriptionController
    @EnvironmentObject var ai: InsightsController
    @Environment(\.openWindow) private var openWindow
    let item: RecordingStore.Item

    var body: some View {
        let _ = tx.revision
        HStack(spacing: 8) {
            Button {
                if let u = item.playableURL { NSWorkspace.shared.open(u) }
            } label: {
                HStack {
                    Image(systemName: item.entry.decodeError == nil ? "play.circle" : "exclamationmark.triangle")
                    if let title = ai.insights(item).title {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(title).lineLimit(1)
                            Text(item.started.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
                        }
                    } else {
                        Text(item.started.formatted(date: .abbreviated, time: .shortened))
                    }
                    Spacer()
                    Text(SyncController.duration(item)).foregroundStyle(.secondary).monospacedDigit()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            transcriptButton.frame(width: 18)
        }
        .font(.callout)
        .contextMenu {
            if item.hasTranscript {
                Button("Show Transcript") { show() }
                Button("Open Transcript .txt") { NSWorkspace.shared.open(item.transcriptTextURL) }
                Button("Redo Title") { ai.retitle(item) }.disabled(ai.onDevice != .available)
            }
            if tx.activeModel != nil {
                Button(item.hasTranscript ? "Re-transcribe" : "Transcribe Now") {
                    item.hasTranscript ? tx.retranscribe(item) : tx.enqueue([item])
                }
                .disabled(tx.current == item.session || tx.isQueued(item))
            }
            Divider()
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([item.oggURL ?? item.folder.appendingPathComponent("plaud_\(item.session).bin")])
            }
            if let ogg = item.oggURL {
                Button("Copy .ogg Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(ogg.path, forType: .string)
                }
            }
        }
    }

    @ViewBuilder private var transcriptButton: some View {
        if tx.current == item.session {
            ProgressView().controlSize(.mini).help("Transcribing…")
        } else if item.hasTranscript {
            Button { show() } label: { Image(systemName: "text.bubble") }.buttonStyle(.borderless).help("Show transcript")
        } else if tx.isQueued(item) {
            Image(systemName: "clock").foregroundStyle(.secondary).help("Waiting to be transcribed")
        } else if tx.activeModel != nil {
            Button { tx.enqueue([item]) } label: { Image(systemName: "text.badge.plus") }
                .buttonStyle(.borderless).foregroundStyle(.secondary).help("Transcribe")
        }
    }

    private func show() {
        NSApp.activate()
        openWindow(id: "transcript", value: item.session)
    }
}

/// One line in the popup: set-up prompt when no model is downloaded, otherwise live status.
struct TranscriptionStrip: View {
    @EnvironmentObject var tx: TranscriptionController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "text.bubble").foregroundStyle(.tint)
                if tx.activeModel == nil && !tx.anyInstalling {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Transcribe on this Mac").font(.callout)
                        Text("Download a Whisper model once; audio stays on your Mac.").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text(tx.status).font(.callout).lineLimit(1)
                }
                Spacer()
                if tx.busy {
                    Button { tx.cancelQueue() } label: { Image(systemName: "stop.circle") }.buttonStyle(.borderless).help("Stop transcribing")
                }
                Button(tx.activeModel == nil && !tx.anyInstalling ? "Set Up…" : "Settings…") {
                    NSApp.activate()
                    openWindow(id: "transcription")
                }
            }
            if let p = tx.currentProgress { ProgressView(value: p).controlSize(.small) }
            if let e = tx.lastError { Text(e).font(.caption).foregroundStyle(.red).lineLimit(2) }
        }
    }
}

struct TranscriptWindow: View {
    @EnvironmentObject var sync: SyncController
    @EnvironmentObject var tx: TranscriptionController
    @EnvironmentObject var ai: InsightsController
    @Environment(\.openWindow) private var openWindow
    let session: UInt32?
    @State private var tab = "transcript"

    var body: some View {
        let _ = tx.revision
        if let item = sync.items.first(where: { $0.session == session }) {
            let ins = ai.insights(item)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ins.title ?? item.started.formatted(date: .complete, time: .shortened)).font(.headline)
                        if ins.title != nil { Text(item.started.formatted(date: .complete, time: .shortened)).font(.subheadline) }
                        if let t = item.transcript {
                            Text("\(SyncController.duration(item)) · \(t.language) · \(tx.model(t.model)?.title ?? t.model)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let ex = ins.excerpt { Text(ex).font(.callout).foregroundStyle(.secondary).padding(.top, 2) }
                    }
                    Spacer()
                    if let u = item.playableURL { Button("Play") { NSWorkspace.shared.open(u) } }
                    Menu {
                        Button("Open .txt") { NSWorkspace.shared.open(item.transcriptTextURL) }.disabled(!item.hasTranscript)
                        Button("Re-transcribe") { tx.retranscribe(item) }.disabled(tx.activeModel == nil || tx.busy)
                        Button("Redo Title") { ai.retitle(item) }.disabled(!item.hasTranscript || ai.onDevice != .available)
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
                }
                .padding(14)
                Picker("", selection: $tab) {
                    Text("Transcript").tag("transcript")
                    ForEach(InsightKind.allCases) { k in Text(k.title).tag(k.rawValue) }
                    Text("Ask").tag("ask")
                }
                .pickerStyle(.segmented).labelsHidden()
                .padding(.horizontal, 14).padding(.bottom, 10)
                .disabled(!item.hasTranscript)
                Divider()
                ScrollView {
                    Group {
                        if tab == "transcript" || !item.hasTranscript {
                            if let t = item.transcript { TranscriptBody(transcript: t) }
                            else if tx.current == item.session { ProgressView(value: tx.currentProgress ?? 0) { Text("Transcribing…") } }
                            else { Text("Not transcribed yet.").foregroundStyle(.secondary) }
                        } else if let k = InsightKind(rawValue: tab) {
                            ClaudePane(item: item, kind: k, onSetUp: setUp)
                        } else {
                            AskPane(item: item, onSetUp: setUp)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                }
            }
        } else {
            Text("Recording not found.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func setUp() { NSApp.activate(); openWindow(id: "ai") }
}

/// Popup line for Claude: status plus Daily Digest and settings.
struct ClaudeStrip: View {
    @EnvironmentObject var ai: InsightsController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles").foregroundStyle(.tint)
            if ai.provider == .none {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Summaries & daily digests").font(.callout)
                    Text("Use your Claude plan via Claude Code, or an API key.").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text(ai.titling != nil ? "Writing titles on this Mac…" : ai.claudeSummary).font(.callout).lineLimit(1)
            }
            Spacer()
            Button("Digest…") { NSApp.activate(); openWindow(id: "digest") }
            Button(ai.provider == .none ? "Set Up…" : "Settings…") { NSApp.activate(); openWindow(id: "ai") }
        }
    }
}

/// Days on the left, that day's digest on the right.
struct DigestWindow: View {
    @EnvironmentObject var sync: SyncController
    @EnvironmentObject var ai: InsightsController
    @Environment(\.openWindow) private var openWindow
    @State private var day: String?

    private var days: [String] {
        var seen = Set<String>()
        return sync.items.map(\.dayKey).filter { seen.insert($0).inserted }
    }

    var body: some View {
        let _ = ai.revision
        NavigationSplitView {
            List(days, id: \.self, selection: $day) { d in
                VStack(alignment: .leading, spacing: 2) {
                    Text(Days.title(d))
                    let n = sync.items.filter { $0.dayKey == d }.count
                    Text("\(n) recording\(n == 1 ? "" : "s")\(ai.digest(d) != nil ? " · digest" : "")").font(.caption).foregroundStyle(.secondary)
                }
                .tag(d)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190)
        } detail: {
            if let day {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(Days.date(day)?.formatted(date: .complete, time: .omitted) ?? day).font(.title2.bold())
                        DigestPane(day: day) { NSApp.activate(); openWindow(id: "ai") }
                    }
                    .padding(20)
                }
            } else {
                Text("Pick a day").foregroundStyle(.secondary)
            }
        }
        .onAppear { if day == nil { day = days.first } }
    }
}
