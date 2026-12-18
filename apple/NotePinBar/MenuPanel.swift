import AppKit
import PlaudInsights
import PlaudKit
import SwiftUI

/// Menu bar icon. Also opens windows that other parts of the app asked for (it's always alive).
struct MenuBarIcon: View {
    @EnvironmentObject var sync: SyncController
    @EnvironmentObject var tx: TranscriptionController
    @EnvironmentObject var license: License
    @ObservedObject private var app = AppModel.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: symbol)
            .onChange(of: app.requestMainWindow) { _, v in if v { app.requestMainWindow = false; openWindow(id: "main") } }
            .onChange(of: app.requestSetupWindow) { _, v in if v { app.requestSetupWindow = false; openWindow(id: "setup") } }
            .onChange(of: app.requestPanelPreview) { _, v in if v { app.requestPanelPreview = false; openWindow(id: "panel-preview") } }
            .task {
                if app.needsSetup { try? await Task.sleep(for: .milliseconds(400)); openWindow(id: "setup") }
            }
    }

    private var symbol: String {
        if !license.unlocked { return "lock" }
        switch sync.state {
        case .connecting: return "arrow.triangle.2.circlepath"
        case .copying: return "arrow.down.circle"
        case .recording: return "record.circle"
        case .bluetoothOff, .bluetoothDenied, .keyRejected: return "exclamationmark.triangle"
        default: return tx.busy ? "text.bubble" : "waveform"
        }
    }
}

struct MenuPanel: View {
    @EnvironmentObject var sync: SyncController
    @EnvironmentObject var tx: TranscriptionController
    @EnvironmentObject var ai: InsightsController
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var license: License
    @EnvironmentObject var updates: Updates
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    private var locked: Bool { !license.unlocked }
    private var unset: Bool { !locked && sync.keys == nil }

    var body: some View {
        VStack(spacing: 0) {
            status
                .padding(16)
                .background(OP.side)
            Rectangle().fill(OP.line).frame(height: 1)
            if !locked && !unset {
                recent
                Rectangle().fill(OP.line).frame(height: 1)
            }
            footer
        }
        .frame(width: 340)
        .background(OP.paper)
        .focusEffectDisabled()
        .onAppear { sync.reloadItems(); Analytics.screen("menu_panel") }
    }

    // MARK: status block

    private struct Look {
        var title: String
        var sub: String
        var led: Color? = OP.led
        var battery = true
        var syncIcon = false
    }

    private var look: Look {
        if locked {
            return license.state == .removed
                ? Look(title: "Your license was removed", sub: "Your recordings are still on this Mac.", battery: false)
                : Look(title: "Enter your license to start", sub: "Your key is in your purchase email.", battery: false)
        }
        if unset { return Look(title: "Finish connecting your pin", sub: "Takes about a minute.", battery: false) }
        switch sync.state {
        case .connecting: return Look(title: "Connecting to your pin…", sub: "Usually a few seconds")
        case let .copying(i, n, _): return Look(title: "Copying \(i) of \(n)", sub: "Keep the pin near your Mac")
        case .recording: return Look(title: "Your pin is recording", sub: "Syncs by itself when you stop", led: Color(red: 1, green: 0.37, blue: 0.34))
        case .notFound: return Look(title: "Can’t find your pin", sub: "Force-quit the Plaud app on your phone, then press the pin to wake it.", battery: false)
        case let .stopped(c, n, user):
            return Look(title: "Copied \(c) of \(n)", sub: user ? "Stopped. The rest copy next time." : "The pin moved too far away. The rest copy next time.", syncIcon: true)
        case .bluetoothOff: return Look(title: "Bluetooth is off", sub: "Turn it on to sync. Your library still works.", battery: false)
        case .bluetoothDenied: return Look(title: "Bluetooth isn’t allowed", sub: "NotePin needs Bluetooth to reach your pin.", battery: false)
        case .keyRejected: return Look(title: "Your pin didn’t unlock", sub: "Sign in to Plaud again to get a new key.", battery: false)
        case .failed: return Look(title: "Sync didn’t finish", sub: "It tries again by itself in 15 minutes.", syncIcon: true)
        case .idle:
            if tx.busy || (tx.paused && !tx.queue.isEmpty) {
                return Look(title: tx.paused ? "Transcribing paused" : "Transcribing \(tx.runIndex) of \(tx.runTotal)",
                            sub: tx.paused ? "\(tx.queue.count) left to transcribe" : "You can take your pin with you now")
            }
            return Look(title: "Up to date", sub: syncedAgo, syncIcon: true)
        }
    }

    private var syncedAgo: String {
        guard let d = sync.lastSync else { return "Not synced yet" }
        let m = Int(Date().timeIntervalSince(d) / 60)
        if m < 1 { return "Synced just now" }
        if m < 60 { return "Synced \(m) minute\(m == 1 ? "" : "s") ago" }
        return "Synced at \(d.formatted(date: .omitted, time: .shortened))"
    }

    private var status: some View {
        let l = look
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                PinGlyph(led: l.led)
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.title).t(14, OP.ink, .semibold)
                    Text(l.sub).t(12, OP.mid, lh: 17).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if l.battery, let b = sync.battery, sync.keys != nil { Text("\(b.percent)%").t(12, OP.mid).help("Pin battery") }
                if l.syncIcon { BoxIconButton(symbol: "arrow.clockwise", help: "Sync now") { sync.syncNow(); Analytics.track("sync_manual") } }
            }
            extra
            if let v = updates.readyVersion {
                HStack(spacing: 10) {
                    Text("NotePin \(v) is ready").t(13, OP.ink, .medium)
                    Spacer()
                    Button { updates.restart() } label: { Text("Restart").t(13, OP.ink, .medium).underline() }
                        .buttonStyle(.plain).disabled(sync.busy)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 9).fill(OP.markSoft))
            }
        }
    }

    @ViewBuilder private var extra: some View {
        if locked {
            Button(license.state == .removed ? "Enter a License…" : "Enter License…") { openSetup() }.buttonStyle(.npPrimary)
        } else if unset {
            Button("Finish Setup") { openSetup() }.buttonStyle(.npPrimary)
        } else {
            switch sync.state {
            case .connecting:
                HStack(spacing: 8) { Bar(value: nil); BoxIconButton(symbol: "stop.fill", help: "Stop") { sync.stop() } }
            case let .copying(_, _, f):
                HStack(spacing: 8) {
                    Bar(value: f)
                    BoxIconButton(symbol: "pause.fill", help: "Pause. What was copied is kept.") { sync.stop() }
                    BoxIconButton(symbol: "stop.fill", help: "Stop") { sync.stop() }
                }
            case .notFound:
                Button("Try Again") { sync.syncNow() }.buttonStyle(.npPrimary)
            case .bluetoothOff, .bluetoothDenied:
                Button("Open Bluetooth Settings") {
                    NSWorkspace.shared.open(URL(string: sync.state == .bluetoothOff
                        ? "x-apple.systempreferences:com.apple.BluetoothSettings"
                        : "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")!)
                }.buttonStyle(.np)
            case .keyRejected:
                Button("Sign In…") { app.setupDone = false; openSetup() }.buttonStyle(.npPrimary)
            case .idle where tx.busy || (tx.paused && !tx.queue.isEmpty):
                HStack(spacing: 8) {
                    Bar(value: tx.runTotal > 0 ? (Double(tx.runIndex - 1) + (tx.currentProgress ?? 0)) / Double(tx.runTotal) : nil)
                    if tx.paused { BoxIconButton(symbol: "play.fill", help: "Resume") { tx.unpause() } }
                    else { BoxIconButton(symbol: "pause.fill", help: "Pause") { tx.pause() } }
                    BoxIconButton(symbol: "stop.fill", help: "Stop transcribing") { tx.cancelQueue() }
                }
            default:
                EmptyView()
            }
        }
    }

    // MARK: recent + footer

    private var recent: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Recent").t(11, OP.mid, .semibold).padding(.horizontal, 8).padding(.bottom, 3)
            if sync.items.isEmpty {
                Text("No recordings yet").t(13, OP.mid).padding(.horizontal, 8).padding(.vertical, 7)
            }
            ForEach(sync.items.prefix(3)) { item in
                RecentRow(title: Library.title(item), meta: "\(Library.shortDay(item.started)) \(item.started.formatted(date: .omitted, time: .shortened)) · \(item.duration)") {
                    app.open(item.session); openMain()
                }
            }
        }
        .padding(8)
    }

    private var footer: some View {
        HStack(spacing: 4) {
            if !locked && !unset { Button("Open Library") { app.closeSettings(); openMain() }.buttonStyle(.np) }
            Spacer()
            if !locked { IconButton(symbol: "gearshape", help: "Settings") { app.openSettings(nil); openMain() } }
            IconButton(symbol: "power", help: "Quit NotePin") { NSApp.terminate(nil) }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private func openMain() { dismiss(); NSApp.activate(ignoringOtherApps: true); openWindow(id: "main") }
    private func openSetup() { dismiss(); NSApp.activate(ignoringOtherApps: true); openWindow(id: "setup") }
}

private struct RecentRow: View {
    let title: String
    let meta: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).t(13, OP.ink, .medium).lineLimit(1)
                    Text(meta).t(12, OP.mid)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(OP.wave)
            }
            .padding(.horizontal, 8).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8).fill(hover ? OP.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}
