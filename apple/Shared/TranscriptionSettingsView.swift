import PlaudKit
import PlaudTranscribe
import SwiftUI

/// Pick, download, switch and delete the on-device Whisper model. Same view on Mac and iPhone.
struct TranscriptionSettingsView: View {
    @EnvironmentObject var tx: TranscriptionController
    @EnvironmentObject var sync: SyncController
    @State private var deleting: WhisperModel?

    private var untranscribed: [RecordingStore.Item] {
        _ = tx.revision
        return sync.items.filter { !$0.hasTranscript && $0.transcribableURL != nil && !tx.isQueued($0) && tx.current != $0.session }
    }

    var body: some View {
        Form {
            Section {
                ForEach(tx.catalog) { m in
                    ModelRow(model: m, deleting: $deleting)
                }
            } header: {
                Text("On-device model")
            } footer: {
                Text("Models aren't built into the app. Download one once from Hugging Face (\(ModelCatalog.repo)); after that it runs entirely on this \(TranscriptionController.deviceName), offline. Your audio never leaves it. Using \(TranscriptionController.bytes(tx.diskBytes)).")
            }

            Section {
                Toggle("Transcribe new recordings automatically", isOn: $tx.autoTranscribe)
                Picker("Language", selection: $tx.language) {
                    ForEach(TranscriptionController.languages, id: \.code) { Text($0.name).tag($0.code) }
                }
            } footer: {
                Text("Auto-detect checks the first 30 seconds of each recording. If you always speak the same language, choosing it is faster and avoids misdetection.")
            }
            .disabled(tx.activeModel == nil)

            if tx.activeModel != nil, tx.busy || !untranscribed.isEmpty {
                Section("Recordings") {
                    if tx.busy {
                        HStack {
                            Text(tx.status)
                            Spacer()
                            Button("Stop") { tx.cancelQueue() }
                        }
                        if let p = tx.currentProgress { ProgressView(value: p) }
                    }
                    if !untranscribed.isEmpty {
                        Button("Transcribe \(untranscribed.count) recording\(untranscribed.count == 1 ? "" : "s") without a transcript") {
                            tx.enqueue(untranscribed)
                        }
                    }
                }
            }
            if let e = tx.lastError {
                Section { Text(e).font(.footnote).foregroundStyle(.red).textSelection(.enabled) }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Delete \(deleting?.title ?? "") model?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { m in
            Button("Delete \(m.title)", role: .destructive) { tx.delete(m.id) }
        } message: { m in
            Text("Frees \(TranscriptionController.bytes(tx.store.bytes(m.id))). Transcripts you already have are kept. You can download it again any time.")
        }
    }
}

private struct ModelRow: View {
    @EnvironmentObject var tx: TranscriptionController
    let model: WhisperModel
    @Binding var deleting: WhisperModel?

    private var phase: TranscriptionController.ModelPhase { tx.phase(model.id) }
    private var active: Bool { tx.activeModel == model.id }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(model.title).fontWeight(.medium)
                    if model.recommended {
                        Text("Recommended").font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(.tint.opacity(0.15), in: Capsule())
                            .foregroundStyle(.tint)
                    }
                }
                Text(model.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                subtitle.font(.caption).monospacedDigit()
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture { if case .ready = phase { tx.use(model.id) } }
    }

    @ViewBuilder private var subtitle: some View {
        switch phase {
        case .absent: Text("\(model.megabytes) MB download").foregroundStyle(.secondary)
        case .downloading(let f): Text("Downloading \(Int(f * 100))% of \(model.megabytes) MB").foregroundStyle(.secondary)
        case .preparing: Text("Preparing for this \(TranscriptionController.deviceName)… one time, can take a few minutes").foregroundStyle(.secondary)
        case .ready: Text(active ? "In use · \(TranscriptionController.bytes(tx.store.bytes(model.id)))" : "Downloaded · \(TranscriptionController.bytes(tx.store.bytes(model.id)))")
            .foregroundStyle(active ? Color.green : Color.secondary)
        case .failed(let e): Text("Download failed: \(e)").foregroundStyle(.red).lineLimit(2)
        }
    }

    @ViewBuilder private var trailing: some View {
        switch phase {
        case .absent:
            Button { tx.install(model.id) } label: { Label("Download", systemImage: "arrow.down.circle") }
                .buttonStyle(.bordered).controlSize(.small)
        case .failed:
            Button("Retry") { tx.install(model.id) }.buttonStyle(.bordered).controlSize(.small)
        case .downloading(let f):
            HStack(spacing: 8) {
                ProgressView(value: f).frame(width: 56)
                Button { tx.cancelInstall(model.id) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).help("Cancel download")
            }
        case .preparing:
            ProgressView().controlSize(.small)
        case .ready:
            HStack(spacing: 10) {
                if active {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title3)
                } else {
                    Button("Use") { tx.use(model.id) }.buttonStyle(.bordered).controlSize(.small)
                }
                Button { deleting = model } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless).foregroundStyle(.red).help("Delete model")
                    .disabled(tx.busy && active)
            }
        }
    }
}

/// Timestamped transcript, selectable. Used by the iOS detail screen and the Mac transcript window.
struct TranscriptBody: View {
    let transcript: Transcript

    var body: some View {
        if transcript.isEmpty {
            Text("No speech detected.").foregroundStyle(.secondary)
        } else {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(Array(transcript.segments.enumerated()), id: \.offset) { _, seg in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(Transcript.stamp(seg.start)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .frame(minWidth: 38, alignment: .trailing)
                        Text(seg.text).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .textSelection(.enabled)
        }
    }
}
