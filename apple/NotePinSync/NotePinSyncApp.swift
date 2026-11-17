import AVFoundation
import PlaudInsights
import PlaudKit
import SwiftUI

@main
struct NotePinSyncApp: App {
    @StateObject private var sync: SyncController
    @StateObject private var tx = TranscriptionController.shared
    @StateObject private var ai = InsightsController.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Both must happen during launch: BGTask registration, and creating the CBCentralManager
        // with its restore identifier so iOS can relaunch us for a pending connection.
        SyncController.registerBackgroundTasks()
        _sync = StateObject(wrappedValue: SyncController.shared)
    }

    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(sync).environmentObject(tx).environmentObject(ai)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { sync.enteredBackground() }
            if phase == .active {
                sync.adoptDroppedKeys(); sync.reloadItems()
                sync.syncNow(.appOpened)   // skipped if the last sync was under a minute ago
                tx.resume()
                ai.backfillTitles()
            }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var sync: SyncController
    @EnvironmentObject var tx: TranscriptionController
    @StateObject private var player = Player()
    @State private var importing = false
    @State private var showLog = false
    @State private var showTranscription = false
    @State private var showAI = false
    @State private var note: String?

    var body: some View {
        NavigationStack {
            Group {
                if let keys = sync.keys { main(keys) } else { onboarding }
            }
            .navigationTitle("NotePin")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(sync.keys == nil ? "Import Keys…" : "Replace Keys…") { importing = true }
                        Button("Transcription…") { showTranscription = true }
                        Button("Titles & Claude…") { showAI = true }
                        Button("Show Log") { showLog = true }
                        if sync.keys != nil {
                            Button("Remove Keys from This iPhone", role: .destructive) { sync.forgetKeys() }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url): note = sync.importKeys(from: url)
                case .failure(let e): note = e.localizedDescription
                }
            }
            .sheet(isPresented: $showTranscription) {
                NavigationStack {
                    TranscriptionSettingsView()
                        .navigationTitle("Transcription")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { showTranscription = false } } }
                }
            }
            .sheet(isPresented: $showAI) {
                NavigationStack {
                    AISettingsView()
                        .navigationTitle("Titles & Claude")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { showAI = false } } }
                }
            }
            .navigationDestination(for: UInt32.self) { session in
                RecordingDetailView(session: session, player: player, showTranscription: $showTranscription)
            }
            .navigationDestination(for: InsightRoute.self) { r in
                InsightRouteView(route: r) { showAI = true }
            }
            .navigationDestination(for: DayRoute.self) { d in
                ScrollView { DigestPane(day: d.day) { showAI = true }.padding() }
                    .navigationTitle("Digest · \(Days.title(d.day))")
                    .navigationBarTitleDisplayMode(.inline)
            }
            .sheet(isPresented: $showLog) {
                NavigationStack {
                    LogView()
                        .navigationTitle("Log")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) { Button("Done") { showLog = false } }
                            ToolbarItem(placement: .topBarLeading) { ShareLink(item: sync.logURL) }
                        }
                }
            }
            .alert(note ?? "", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) {
                Button("OK") {}
            }
        }
    }

    private var onboarding: some View {
        VStack(spacing: 18) {
            Image(systemName: "waveform.circle.fill").font(.system(size: 64)).foregroundStyle(.tint)
            Text("Import your pin's keys").font(.title2.bold())
            Text("Easiest: on your Mac run scripts/push_keys_to_iphone.sh. The keys arrive over Wi-Fi and go straight into this iPhone's Keychain. Or import a notepin-keys.json from Files.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Import notepin-keys.json") { importing = true }
                .buttonStyle(.borderedProminent)
        }
        .padding(32)
    }

    private func main(_ keys: KeyBundle) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Pin \(keys.maskedSerial)", systemImage: "waveform.circle.fill").font(.headline)
                        Spacer()
                        if let b = sync.battery { BatteryBadge(battery: b, at: sync.batteryAt).font(.subheadline) }
                    }
                    Text(sync.status).font(.subheadline).foregroundStyle(.secondary)
                    if let p = sync.progress { ProgressView(value: p) }
                    if let e = sync.lastError {
                        Text(e).font(.footnote).foregroundStyle(.red).textSelection(.enabled)
                    }
                    Button {
                        sync.syncNow()
                    } label: {
                        Label(sync.busy ? "Syncing…" : "Sync Now", systemImage: "arrow.triangle.2.circlepath")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(sync.busy)
                }
                .padding(.vertical, 4)
                Toggle("Sync in background", isOn: $sync.autoSync)
            } footer: {
                Text("Force-quit the Plaud app before syncing: the pin stays hidden while the Plaud app is connected. While the pin is recording it can't send its list, so NotePin waits and syncs as soon as you stop the recording. Background sync is best effort. After the first manual sync, iOS reconnects when the pin is in range, at most every 20 minutes.")
            }

            if tx.activeModel == nil && !tx.anyInstalling {
                Section {
                    Button { showTranscription = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "text.bubble.fill").font(.title2).foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Transcribe on this iPhone").foregroundStyle(.primary)
                                Text("Download a Whisper model once. Recordings are transcribed on the phone and never uploaded.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                }
            } else if tx.busy || tx.anyInstalling || tx.lastError != nil {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label(tx.status, systemImage: "text.bubble")
                            Spacer()
                            if tx.busy { Button("Stop") { tx.cancelQueue() }.buttonStyle(.borderless) }
                        }
                        if let p = tx.currentProgress { ProgressView(value: p) }
                        if let e = tx.lastError { Text(e).font(.footnote).foregroundStyle(.red) }
                    }
                    .onTapGesture { showTranscription = true }
                }
            }

            if sync.items.isEmpty {
                Section("Recordings") { Text("Nothing synced yet").foregroundStyle(.secondary) }
            }
            ForEach(days, id: \.self) { day in
                let dayItems = sync.items.filter { $0.dayKey == day }
                Section {
                    ForEach(dayItems) { item in
                        NavigationLink(value: item.session) {
                            RecordingListRow(item: item, player: player)
                        }
                    }
                } header: {
                    HStack {
                        Text(Days.title(day))
                        Spacer()
                        if dayItems.contains(where: { $0.hasTranscript }) {
                            NavigationLink(value: DayRoute(day: day)) {
                                Label("Digest", systemImage: "sun.max").font(.caption.weight(.semibold)).textCase(nil)
                            }
                        }
                    }
                }
            }
        }
        .refreshable { sync.syncNow() }
    }

    /// Day keys, newest first.
    private var days: [String] {
        var seen = Set<String>()
        return sync.items.map(\.dayKey).filter { seen.insert($0).inserted }
    }
}

struct InsightRoute: Hashable { let session: UInt32; let kind: String }
struct DayRoute: Hashable { let day: String }

/// A pushed screen for one Claude result (or the Ask screen).
struct InsightRouteView: View {
    @EnvironmentObject var sync: SyncController
    let route: InsightRoute
    let onSetUp: () -> Void

    var body: some View {
        if let item = sync.items.first(where: { $0.session == route.session }) {
            ScrollView {
                Group {
                    if let k = InsightKind(rawValue: route.kind) {
                        ClaudePane(item: item, kind: k, autoStart: true, onSetUp: onSetUp)
                    } else {
                        AskPane(item: item, onSetUp: onSetUp)
                    }
                }
                .padding()
            }
            .navigationTitle(InsightKind(rawValue: route.kind)?.title ?? "Ask Claude")
            .navigationBarTitleDisplayMode(.inline)
        } else {
            Text("Recording not found").foregroundStyle(.secondary)
        }
    }
}

struct RecordingListRow: View {
    @EnvironmentObject var tx: TranscriptionController
    @EnvironmentObject var ai: InsightsController
    let item: RecordingStore.Item
    @ObservedObject var player: Player

    var body: some View {
        let _ = tx.revision
        let ins = ai.insights(item)
        HStack(spacing: 12) {
            Button {
                player.toggle(item)
            } label: {
                Image(systemName: player.playing == item.session ? "stop.circle.fill" : "play.circle.fill").font(.title)
            }
            .buttonStyle(.borderless)
            .disabled(item.playableURL == nil)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(ins.title ?? item.started.formatted(date: .omitted, time: .shortened)).lineLimit(1)
                    Spacer()
                    Text(SyncController.duration(item)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Group {
                    if tx.current == item.session {
                        Text("Transcribing… \(Int((tx.currentProgress ?? 0) * 100))%")
                    } else if tx.isQueued(item) {
                        Text("Waiting to transcribe")
                    } else if ins.title != nil {
                        Text("\(item.started.formatted(date: .omitted, time: .shortened)) · \(ins.excerpt ?? "")").lineLimit(2)
                    } else if ai.titling == item.session {
                        Text("Writing a title…")
                    } else if let t = item.transcript {
                        Text(t.isEmpty ? "No speech detected" : t.text).lineLimit(2)
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct RecordingDetailView: View {
    @EnvironmentObject var sync: SyncController
    @EnvironmentObject var tx: TranscriptionController
    @EnvironmentObject var ai: InsightsController
    let session: UInt32
    @ObservedObject var player: Player
    @Binding var showTranscription: Bool

    var body: some View {
        let _ = tx.revision
        if let item = sync.items.first(where: { $0.session == session }) {
            List {
                Section {
                    HStack(spacing: 14) {
                        Button {
                            player.toggle(item)
                        } label: {
                            Image(systemName: player.playing == item.session ? "stop.circle.fill" : "play.circle.fill")
                                .font(.system(size: 44))
                        }
                        .buttonStyle(.borderless)
                        .disabled(item.playableURL == nil)
                        VStack(alignment: .leading, spacing: 2) {
                            if let title = ai.insights(item).title { Text(title).font(.headline) }
                            Text(item.started.formatted(date: .complete, time: .shortened))
                                .font(ai.insights(item).title == nil ? .headline : .subheadline)
                            Text(SyncController.duration(item)).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    if let ex = ai.insights(item).excerpt {
                        Text(ex).font(.callout).foregroundStyle(.secondary)
                    }
                }

                if item.hasTranscript {
                    Section {
                        ForEach(InsightKind.allCases) { k in
                            NavigationLink(value: InsightRoute(session: item.session, kind: k.rawValue)) {
                                ClaudeRow(item: item, kind: k)
                            }
                        }
                        NavigationLink(value: InsightRoute(session: item.session, kind: "ask")) {
                            let n = ai.insights(item).asks.count
                            LabeledContent { if n > 0 { Text("\(n)") } } label: { Label("Ask Claude", systemImage: "bubble.left.and.text.bubble.right") }
                        }
                    } header: {
                        Text("Claude")
                    } footer: {
                        Text(ai.claudeReady ? ai.claudeSummary : "Connect Claude in Titles & Claude to use these.")
                    }
                }

                Section {
                    if let t = item.transcript {
                        TranscriptBody(transcript: t).padding(.vertical, 4)
                    } else if tx.current == item.session {
                        ProgressView(value: tx.currentProgress ?? 0) { Text("Transcribing on this iPhone…") }
                    } else if tx.isQueued(item) {
                        Label("Waiting for the recording before it", systemImage: "clock").foregroundStyle(.secondary)
                    } else if tx.activeModel == nil {
                        Button("Choose a transcription model…") { showTranscription = true }
                    } else {
                        Button { tx.enqueue([item]) } label: { Label("Transcribe", systemImage: "text.bubble") }
                    }
                } header: {
                    Text("Transcript")
                } footer: {
                    if let t = item.transcript {
                        Text("\(tx.model(t.model)?.title ?? t.model) · \(t.language) · took \(Int(t.processingSeconds.rounded())) s")
                    }
                }
            }
            .navigationTitle(item.started.formatted(date: .abbreviated, time: .shortened))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if item.hasTranscript {
                            ShareLink(item: item.transcriptTextURL) { Label("Share Transcript", systemImage: "doc.text") }
                            Button { ai.retitle(item) } label: { Label("Redo Title", systemImage: "textformat") }
                                .disabled(ai.onDevice != .available)
                            Button { tx.retranscribe(item) } label: { Label("Re-transcribe", systemImage: "arrow.clockwise") }
                                .disabled(tx.activeModel == nil || tx.busy)
                        }
                        if let ogg = item.oggURL {
                            ShareLink(item: ogg) { Label("Share Audio (.ogg)", systemImage: "waveform") }
                        }
                    } label: { Image(systemName: "square.and.arrow.up") }
                }
            }
        } else {
            Text("Recording not found").foregroundStyle(.secondary)
        }
    }
}

/// One Claude row in the detail screen: verb when empty, live state while running, title + preview when done.
struct ClaudeRow: View {
    @EnvironmentObject var ai: InsightsController
    let item: RecordingStore.Item
    let kind: InsightKind

    var body: some View {
        let job = InsightsController.Job.rec(item.session, kind.rawValue)
        let res = ai.insights(item).result(kind)
        HStack {
            Label(res == nil ? kind.verb : kind.title, systemImage: kind.symbol)
            Spacer()
            if ai.isRunning(job) { ProgressView().controlSize(.small) }
            else if ai.errors[job] != nil { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
            else if res != nil { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.caption) }
        }
    }
}

@MainActor
final class Player: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var playing: UInt32?
    private var player: AVAudioPlayer?

    func toggle(_ item: RecordingStore.Item) {
        if playing == item.session {
            player?.stop(); playing = nil; return
        }
        guard let url = item.playableURL else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        player = try? AVAudioPlayer(contentsOf: url)
        player?.delegate = self
        playing = player?.play() == true ? item.session : nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.playing = nil } }
    }
}
