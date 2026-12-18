import AppKit
import PlaudInsights
import PlaudKit
import SwiftUI

struct MainWindow: View {
    @EnvironmentObject var sync: SyncController
    @EnvironmentObject var tx: TranscriptionController
    @EnvironmentObject var ai: InsightsController
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var player: Player
    @EnvironmentObject var license: License

    var body: some View {
        HStack(spacing: 0) {
            Group {
                if let s = app.settings { SettingsSidebar(section: s) } else { Sidebar() }
            }
            .frame(width: 264)
            Rectangle().fill(OP.line).frame(width: 1)
            Group {
                if let s = app.settings { SettingsPane(section: s) } else { content }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(OP.paper)
        }
        .background(OP.paper)
        .ignoresSafeArea()
        .focusEffectDisabled()
        .onAppear {
            sync.reloadItems()
            if app.selected == nil { app.selected = sync.items.first?.session }
            Analytics.screen("main_window")
        }
        .onChange(of: sync.items.map(\.session)) { _, v in
            if app.selected == nil || !v.contains(app.selected!) { app.selected = v.first }
        }
        .onKeyPress(.space) {
            guard app.settings == nil, app.place == .recordings, app.renaming == nil, let s = app.selected else { return .ignored }
            if NSApp.keyWindow?.firstResponder is NSTextView { return .ignored }
            if player.session != s, let i = sync.items.first(where: { $0.session == s }) { player.load(i) }
            player.toggle()
            return .handled
        }
        .onKeyPress(.escape) {
            if app.renaming != nil { app.renaming = nil; return .handled }
            if app.settings != nil { app.closeSettings(); return .handled }
            if !app.query.isEmpty { app.query = ""; return .handled }
            return .ignored
        }
        .sheet(item: Binding(get: { app.exporting.flatMap { s in sync.items.first { $0.session == s } } }, set: { _ in app.exporting = nil })) { item in
            ExportSheet(item: item)
        }
        .overlay { if let s = app.confirmDelete, let item = sync.items.first(where: { $0.session == s }) { DeleteAlert(item: item) } }
        .overlayPreferenceValue(WindowOverlayKey.self) { box in if let box { box.view } }
    }

    @ViewBuilder private var content: some View {
        switch app.place {
        case .actionItems: ActionItemsView()
        case .digest: DigestView()
        case .recordings:
            if sync.keys == nil && sync.items.isEmpty {
                CenterMessage(icon: "antenna.radiowaves.left.and.right", title: "Connect your pin",
                              message: "You skipped this during setup. It takes about a minute, and you need the pin with you.") {
                    Button("Finish Setup") { app.requestSetupWindow = true }.buttonStyle(.npPrimary)
                }
            } else if sync.items.isEmpty {
                CenterMessage(icon: "waveform", title: "No recordings yet",
                              message: "Record something on your pin, then bring it near your Mac. Recordings arrive by themselves.") {
                    Button("Sync Now") { sync.syncNow() }.buttonStyle(.npPrimary).disabled(sync.busy)
                }
            } else if let s = app.selected, let item = sync.items.first(where: { $0.session == s }) {
                RecordingView(item: item).id(item.session)
            } else {
                CenterMessage(icon: "waveform", title: "Pick a recording", message: "Choose one on the left.") { EmptyView() }
            }
        }
    }
}

// MARK: sidebar

struct Sidebar: View {
    @EnvironmentObject var sync: SyncController
    @EnvironmentObject var tx: TranscriptionController
    @EnvironmentObject var ai: InsightsController
    @EnvironmentObject var app: AppModel
    @FocusState private var searchFocused: Bool

    private var openActions: Int {
        sync.items.reduce(0) { $0 + (ai.insights($1).notes?.actions.filter { !$0.done }.count ?? 0) }
    }

    var body: some View {
        let _ = (tx.revision, ai.revision)
        VStack(spacing: 0) {
            Color.clear.frame(height: 44)   // traffic lights live here
            search
            if app.query.isEmpty {
                VStack(spacing: 1) {
                    NavRow(symbol: "waveform", title: "Recordings", count: sync.items.isEmpty ? nil : "\(sync.items.count)", on: app.place == .recordings) { app.place = .recordings }
                    NavRow(symbol: "checklist", title: "Action Items", count: openActions > 0 ? "\(openActions)" : nil, on: app.place == .actionItems) { app.place = .actionItems }
                    NavRow(symbol: "sun.max", title: "Daily Digest", count: nil, on: app.place == .digest) { app.place = .digest }
                }
                .padding(.top, 10)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Library.days(sync.items), id: \.0) { day, items in
                            Text(Library.dayTitle(day)).t(11, OP.mid, .semibold).padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 4)
                            ForEach(items) { item in RecordingRow(item: item) }
                        }
                    }
                    .padding(.bottom, 8)
                }
                .scrollIndicators(.never)
            } else {
                results
            }
            Spacer(minLength: 0)
            PinStatusRow()
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 12)
        .background(OP.side)
        .onChange(of: app.focusSearch) { _, _ in searchFocused = true }
    }

    private var search: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(OP.mid)
            TextField("Search", text: $app.query).textFieldStyle(.plain).font(.sf(13)).focused($searchFocused).textContentType(nil).autocorrectionDisabled()
                .onSubmit { if let h = Library.search(app.query, in: sync.items).first { app.open(h.item.session, at: h.at) } }
            if app.query.isEmpty {
                Text("⌘F").t(11, OP.mid)
            } else {
                Button { app.query = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(OP.mid) }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8).fill(OP.field))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(searchFocused || !app.query.isEmpty ? OP.ink : OP.line, lineWidth: 1))
    }

    private var results: some View {
        let hits = Library.search(app.query, in: sync.items)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                if hits.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("No results").t(13, OP.ink, .semibold)
                        Text("Nothing in your titles or transcripts mentions “\(app.query)”.").t(12, OP.mid, lh: 18)
                    }
                    .padding(.horizontal, 10).padding(.top, 18)
                } else {
                    Text("\(hits.count) result\(hits.count == 1 ? "" : "s")").t(11, OP.mid, .semibold).padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 4)
                    ForEach(hits) { h in
                        SideRow(title: Library.title(h.item), meta: h.snippet, on: app.selected == h.item.session) {
                            app.open(h.item.session, at: h.at)
                            Analytics.track("search_result_opened")
                        }
                    }
                }
            }
        }
        .scrollIndicators(.never)
        .onChange(of: app.query) { _, q in if q.count == 3 { Analytics.track("search_used") } }
    }
}

struct NavRow: View {
    let symbol: String
    let title: String
    var count: String?
    let on: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(on ? OP.ink : OP.mid).frame(width: 18)
                Text(title).t(13, OP.ink, on ? .semibold : .regular)
                Spacer()
                if let count { Text(count).t(12, OP.mid) }
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 7).fill(on || hover ? OP.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}

struct SideRow: View {
    let title: String
    let meta: String
    var metaColor: Color = OP.mid
    let on: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).t(13, OP.ink, .medium).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Text(meta).t(12, metaColor, lh: 16).lineLimit(2)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(on ? OP.hover : hover ? OP.hover.opacity(0.6) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}

struct RecordingRow: View {
    let item: RecordingStore.Item
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var tx: TranscriptionController

    var body: some View {
        let failed = tx.failed[item.session] != nil
        let meta: String = {
            if tx.current == item.session { return "Transcribing, \(Int((tx.currentProgress ?? 0) * 100))%" }
            if tx.isQueued(item) { return "Waiting to transcribe" }
            if failed { return "Couldn’t transcribe" }
            return Library.meta(item)
        }()
        SideRow(title: Library.title(item), meta: meta, metaColor: failed ? OP.bad : OP.mid, on: app.place == .recordings && app.selected == item.session) {
            app.place = .recordings
            app.selected = item.session
        }
        .contextMenu { RecordingMenu(item: item) }
    }
}

/// Bottom of the sidebar: pin status, sync, and the Settings gear (same place in every view).
struct PinStatusRow: View {
    @EnvironmentObject var sync: SyncController
    @EnvironmentObject var tx: TranscriptionController
    @EnvironmentObject var app: AppModel

    var body: some View {
        HStack(spacing: 8) {
            PinGlyph(width: 12, height: 24, led: sync.keys == nil ? nil : OP.led).padding(.trailing, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(line1).t(12, OP.ink, .medium).lineLimit(1)
                Text(line2).t(11, OP.mid).lineLimit(1)
            }
            Spacer(minLength: 0)
            if sync.keys != nil {
                IconButton(symbol: "arrow.triangle.2.circlepath", size: 14, box: 20, help: "Sync now") { sync.syncNow() }.disabled(sync.busy)
            }
            IconButton(symbol: "gearshape", size: 15, box: 24, selected: app.settings != nil, help: "Settings  ⌘,") { app.openSettings(nil) }
        }
        .padding(.leading, 9).padding(.trailing, 4).padding(.vertical, 8)
    }

    private var line1: String {
        if sync.keys == nil { return "No pin yet" }
        switch sync.state {
        case .connecting: return "Connecting…"
        case let .copying(i, n, _): return "Copying \(i) of \(n)"
        case .recording: return "Your pin is recording"
        case .bluetoothOff: return "Bluetooth is off"
        case .keyRejected: return "Your pin didn’t unlock"
        default: return tx.busy ? "Transcribing \(tx.runIndex) of \(tx.runTotal)" : "Your pin is up to date"
        }
    }

    private var line2: String {
        if sync.keys == nil { return "Finish setup to sync" }
        var parts: [String] = []
        if let b = sync.battery { parts.append("\(b.percent)% battery") }
        if let d = sync.lastSync { parts.append("synced \(Library.clock(d))") }
        return parts.isEmpty ? "Not synced yet" : parts.joined(separator: " · ")
    }
}
