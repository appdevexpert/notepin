import AVFoundation
import PlaudKit
import SwiftUI

@main
struct NotePinSyncApp: App {
    @StateObject private var sync: SyncController
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Both must happen during launch: BGTask registration, and creating the CBCentralManager
        // with its restore identifier so iOS can relaunch us for a pending connection.
        SyncController.registerBackgroundTasks()
        _sync = StateObject(wrappedValue: SyncController.shared)
    }

    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(sync)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { sync.enteredBackground() }
            if phase == .active { sync.adoptDroppedKeys(); sync.reloadItems() }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var sync: SyncController
    @StateObject private var player = Player()
    @State private var importing = false
    @State private var showLog = false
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

            Section("Recordings") {
                if sync.items.isEmpty {
                    Text("Nothing synced yet").foregroundStyle(.secondary)
                }
                ForEach(sync.items) { item in
                    HStack(spacing: 12) {
                        Button {
                            player.toggle(item)
                        } label: {
                            Image(systemName: player.playing == item.session ? "stop.circle.fill" : "play.circle.fill")
                                .font(.title)
                        }
                        .buttonStyle(.borderless)
                        .disabled(item.playableURL == nil)
                        VStack(alignment: .leading) {
                            Text(item.started.formatted(date: .abbreviated, time: .shortened))
                            Text(SyncController.duration(item)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let ogg = item.oggURL {
                            ShareLink(item: ogg) { Image(systemName: "square.and.arrow.up") }
                                .buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
        .refreshable { sync.syncNow() }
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
