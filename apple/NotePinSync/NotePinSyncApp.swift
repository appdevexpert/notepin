import AVFoundation
import PlaudKit
import SwiftUI

@main
struct NotePinSyncApp: App {
    @StateObject private var sync: SyncController
    @StateObject private var tx = TranscriptionController.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Both must happen during launch: BGTask registration, and creating the CBCentralManager
        // with its restore identifier so iOS can relaunch us for a pending connection.
        SyncController.registerBackgroundTasks()
        _sync = StateObject(wrappedValue: SyncController.shared)
    }

    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(sync).environmentObject(tx)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { sync.enteredBackground() }
            if phase == .active {
                sync.adoptDroppedKeys(); sync.reloadItems()
                sync.syncNow(.appOpened)   // skipped if the last sync was under a minute ago
                tx.resume()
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
            .navigationDestination(for: UInt32.self) { session in
                RecordingDetailView(session: session, player: player, showTranscription: $showTranscription)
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
                Text("Wake the pin with its button and close the Plaud app before syncing: the pin stays hidden while the Plaud app is connected. Background sync is best effort. After the first manual sync, iOS reconnects when the pin is in range, at most every 20 minutes.")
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

            Section("Recordings") {
                if sync.items.isEmpty {
                    Text("Nothing synced yet").foregroundStyle(.secondary)
                }
                ForEach(sync.items) { item in
                    NavigationLink(value: item.session) {
                        RecordingListRow(item: item, player: player)
                    }
                }
            }
        }
        .refreshable { sync.syncNow() }
    }
}

struct RecordingListRow: View {
    @EnvironmentObject var tx: TranscriptionController
    let item: RecordingStore.Item
    @ObservedObject var player: Player

    var body: some View {
        let _ = tx.revision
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
                    Text(item.started.formatted(date: .abbreviated, time: .shortened))
                    Spacer()
                    Text(SyncController.duration(item)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Group {
                    if tx.current == item.session {
                        Text("Transcribing… \(Int((tx.currentProgress ?? 0) * 100))%")
                    } else if tx.isQueued(item) {
                        Text("Waiting to transcribe")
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
                            Text(item.started.formatted(date: .complete, time: .shortened)).font(.headline)
                            Text(SyncController.duration(item)).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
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
