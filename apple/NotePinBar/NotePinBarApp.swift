import AppKit
import PlaudKit
import SwiftUI

@main
struct NotePinBarApp: App {
    @StateObject private var sync = SyncController.shared
    @StateObject private var tx = TranscriptionController.shared

    var body: some Scene {
        MenuBarExtra {
            MenuPanel().environmentObject(sync).environmentObject(tx)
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
                .environmentObject(sync).environmentObject(tx)
                .frame(minWidth: 520, minHeight: 420)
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
        .onAppear { sync.reloadItems() }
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
                    Text(item.started.formatted(date: .abbreviated, time: .shortened))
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
    let session: UInt32?

    var body: some View {
        let _ = tx.revision
        if let item = sync.items.first(where: { $0.session == session }) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    VStack(alignment: .leading) {
                        Text(item.started.formatted(date: .complete, time: .shortened)).font(.headline)
                        if let t = item.transcript {
                            Text("\(SyncController.duration(item)) · \(t.language) · \(tx.model(t.model)?.title ?? t.model)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let u = item.playableURL { Button("Play") { NSWorkspace.shared.open(u) } }
                    Button("Open .txt") { NSWorkspace.shared.open(item.transcriptTextURL) }.disabled(!item.hasTranscript)
                    Button("Re-transcribe") { tx.retranscribe(item) }.disabled(tx.activeModel == nil || tx.busy)
                }
                .padding(14)
                Divider()
                ScrollView {
                    Group {
                        if let t = item.transcript { TranscriptBody(transcript: t) }
                        else if tx.current == item.session { ProgressView(value: tx.currentProgress ?? 0) { Text("Transcribing…") } }
                        else { Text("Not transcribed yet.").foregroundStyle(.secondary) }
                    }
                    .padding(14)
                }
            }
        } else {
            Text("Recording not found.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
