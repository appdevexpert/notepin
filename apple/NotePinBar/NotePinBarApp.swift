import AppKit
import PlaudKit
import SwiftUI

@main
struct NotePinBarApp: App {
    @StateObject private var sync = SyncController.shared

    var body: some Scene {
        MenuBarExtra {
            MenuPanel().environmentObject(sync)
        } label: {
            Image(systemName: sync.busy ? "arrow.triangle.2.circlepath.circle.fill"
                  : sync.lastError != nil ? "exclamationmark.circle" : "waveform.circle")
        }
        .menuBarExtraStyle(.window)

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
    let item: RecordingStore.Item

    var body: some View {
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
        .font(.callout)
        .contextMenu {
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
}
