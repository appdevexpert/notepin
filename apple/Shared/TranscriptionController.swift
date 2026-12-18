import Foundation
import PlaudKit
import PlaudInsights
import PlaudTranscribe
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// On-device transcription: model downloads/deletes, settings, and a one-at-a-time queue of recordings.
@MainActor
final class TranscriptionController: ObservableObject {
    static let shared = TranscriptionController()

    enum ModelPhase: Equatable {
        case absent
        case downloading(Double)
        case preparing
        case ready
        case failed(String)
    }

    let catalog = ModelCatalog.models()
    let store = ModelStore(root: ModelStore.defaultRoot())
    private let transcriber: Transcriber

    @Published private(set) var phases: [String: ModelPhase] = [:]
    @Published private(set) var activeModel: String?
    @Published var autoTranscribe: Bool { didSet { defaults.set(autoTranscribe, forKey: K.auto) } }
    /// "" = auto-detect, otherwise an ISO 639-1 code.
    @Published var language: String { didSet { defaults.set(language, forKey: K.lang) } }
    @Published private(set) var current: UInt32?
    @Published private(set) var currentProgress: Double?
    @Published private(set) var queue: [RecordingStore.Item] = []
    @Published private(set) var lastError: String?
    /// Recordings whose last transcription failed, with the reason in plain words.
    @Published private(set) var failed: [UInt32: String] = [:]
    /// Paused by the user: the queue is kept and nothing runs until `unpause()`.
    @Published private(set) var paused = false
    /// Position in the current run, for "Transcribing 1 of 5".
    var runIndex: Int { doneInRun + 1 }
    var runTotal: Int { doneInRun + queue.count }
    /// Called when an automatic run finishes, with the recordings it transcribed.
    var onRunFinished: (([RecordingStore.Item]) -> Void)?
    private var doneItems: [RecordingStore.Item] = []
    /// Bumped whenever a transcript is written, so views re-read files.
    @Published private(set) var revision = 0
    @Published private(set) var diskBytes: Int64 = 0

    private let defaults = UserDefaults.standard
    private enum K { static let active = "tx.activeModel", auto = "tx.auto", lang = "tx.language" }
    private var installs: [String: Task<Void, Never>] = [:]
    private var worker: Task<Void, Never>?
    private var doneInRun = 0
    private var runWasAutomatic = false

    static let languages: [(code: String, name: String)] = [
        ("", "Auto-detect"), ("en", "English"), ("hi", "Hindi"), ("te", "Telugu"), ("ta", "Tamil"),
        ("kn", "Kannada"), ("mr", "Marathi"), ("bn", "Bengali"), ("es", "Spanish"), ("fr", "French"),
        ("de", "German"), ("pt", "Portuguese"), ("ja", "Japanese"), ("zh", "Chinese"), ("ar", "Arabic"),
    ]

    private init() {
        transcriber = Transcriber(store: store)
        autoTranscribe = defaults.object(forKey: K.auto) as? Bool ?? true
        language = defaults.string(forKey: K.lang) ?? ""
        refreshModels()
        if let a = defaults.string(forKey: K.active), store.isInstalled(a) { activeModel = a }
        else { activeModel = catalog.first { store.isInstalled($0.id) }?.id }
    }

    // MARK: models

    func phase(_ id: String) -> ModelPhase { phases[id] ?? .absent }
    func model(_ id: String?) -> WhisperModel? { id.flatMap { i in catalog.first { $0.id == i } } }
    var anyInstalling: Bool { !installs.isEmpty }

    private func refreshModels() {
        for m in catalog where installs[m.id] == nil {
            phases[m.id] = store.isInstalled(m.id) ? .ready : (phases[m.id].flatMap { if case .failed = $0 { return $0 } else { return nil } } ?? .absent)
        }
        diskBytes = store.totalBytes
    }

    func install(_ id: String) {
        guard installs[id] == nil else { return }
        phases[id] = .downloading(0)
        #if os(iOS)
        let bg = UIApplication.shared.beginBackgroundTask(withName: "Model download")
        #endif
        installs[id] = Task {
            do {
                try await store.install(id, downloaded: { f in
                    Task { @MainActor in
                        let c = TranscriptionController.shared
                        if case .downloading = c.phases[id] { c.phases[id] = .downloading(f) }
                    }
                }, preparing: {
                    Task { @MainActor in TranscriptionController.shared.phases[id] = .preparing }
                })
                phases[id] = .ready
                if activeModel == nil || !store.isInstalled(activeModel!) { use(id) }
            } catch {
                try? store.delete(id)
                phases[id] = Task.isCancelled || error is CancellationError ? .absent : .failed(Self.short(error))
            }
            installs[id] = nil
            diskBytes = store.totalBytes
            #if os(iOS)
            UIApplication.shared.endBackgroundTask(bg)
            #endif
        }
    }

    func cancelInstall(_ id: String) {
        installs[id]?.cancel()
    }

    func delete(_ id: String) {
        if activeModel == id {
            worker?.cancel(); worker = nil; queue = []; current = nil; currentProgress = nil
            activeModel = nil
            defaults.removeObject(forKey: K.active)
            Task { await transcriber.unload() }
        }
        try? store.delete(id)
        phases[id] = .absent
        if activeModel == nil, let other = catalog.first(where: { store.isInstalled($0.id) }) { use(other.id) }
        diskBytes = store.totalBytes
    }

    func use(_ id: String) {
        guard store.isInstalled(id) else { return }
        activeModel = id
        defaults.set(id, forKey: K.active)
    }

    // MARK: queue

    func isQueued(_ item: RecordingStore.Item) -> Bool { queue.contains { $0.session == item.session } }

    /// Called by SyncController with freshly pulled recordings.
    func newRecordings(_ items: [RecordingStore.Item]) {
        guard autoTranscribe, activeModel != nil else { return }
        enqueue(items, automatic: true)
    }

    func enqueue(_ items: [RecordingStore.Item], automatic: Bool = false) {
        guard activeModel != nil else { return }
        let fresh = items.filter { i in i.transcribableURL != nil && current != i.session && !isQueued(i) }
        guard !fresh.isEmpty else { return }
        if worker == nil { doneInRun = 0; doneItems = []; runWasAutomatic = automatic }
        for i in fresh { failed[i.session] = nil }
        queue.append(contentsOf: fresh.sorted { $0.session < $1.session })
        startWorker()
    }

    func retranscribe(_ item: RecordingStore.Item) {
        Transcript.remove(folder: item.folder, session: item.session)
        revision += 1
        enqueue([item])
    }

    /// User pressed Stop: drop everything that's waiting. (A background-time expiry only cancels the worker,
    /// so the queue survives and `resume()` picks it up when the app is opened again.)
    func cancelQueue() {
        worker?.cancel()
        queue.removeAll()
        paused = false
    }

    /// Keeps the queue; the recording being transcribed starts again on unpause.
    func pause() { paused = true; worker?.cancel() }
    func unpause() { paused = false; resume() }

    /// iOS: resume a queue that was interrupted when the app went to the background.
    func resume() { if worker == nil, !paused, !queue.isEmpty { startWorker() } }

    private func startWorker() {
        guard worker == nil, !paused else { return }
        #if os(iOS)
        let bg = UIApplication.shared.beginBackgroundTask(withName: "Transcription") {
            MainActor.assumeIsolated { TranscriptionController.shared.worker?.cancel() }
        }
        #endif
        worker = Task {
            while !Task.isCancelled, let item = queue.first, let model = activeModel {
                current = item.session; currentProgress = 0; lastError = nil
                do {
                    guard let audio = item.transcribableURL else { throw TranscribeError.noAudio(item.session) }
                    let own = Insights.load(folder: item.folder, session: item.session).language
                    let lang = own ?? (language.isEmpty ? nil : language)
                    let tr = try await transcriber.transcribe(audio, model: model, language: lang) { p in
                        Task { @MainActor in
                            let c = TranscriptionController.shared
                            if c.current == item.session { c.currentProgress = p }
                        }
                    }
                    try tr.save(folder: item.folder, session: item.session, started: item.started)
                    SyncController.shared.append("transcribed \(item.session) with \(model): \(tr.segments.count) segments, \(tr.language), \(String(format: "%.1f", tr.processingSeconds)) s")
                    doneInRun += 1
                    doneItems.append(item)
                    revision += 1
                    queue.removeAll { $0.session == item.session }
                    InsightsController.shared.transcriptSaved(item)
                } catch {
                    if Task.isCancelled { break }
                    lastError = "Recording \(item.started.formatted(date: .abbreviated, time: .shortened)): \(Self.short(error))"
                    failed[item.session] = Self.reason(error)
                    revision += 1
                    SyncController.shared.append("transcription failed for \(item.session): \(error)")
                    queue.removeAll { $0.session == item.session }
                }
            }
            current = nil; currentProgress = nil
            worker = nil
            if doneInRun > 0, runWasAutomatic, !paused {
                if let f = onRunFinished { f(doneItems) }
                else { Notifier.post("Transcripts ready", "\(doneInRun) new recording\(doneInRun == 1 ? "" : "s") transcribed on this device.") }
            }
            #if os(iOS)
            UIApplication.shared.endBackgroundTask(bg)
            #endif
        }
    }

    // MARK: display

    var status: String {
        if current != nil {
            let pct = currentProgress.map { " · \(Int($0 * 100))%" } ?? ""
            return "Transcribing \(doneInRun + 1) of \(doneInRun + queue.count)\(pct)"
        }
        if let (id, p) = phases.first(where: { if case .downloading = $0.value { return true }; return false }),
           case let .downloading(f) = p {
            return "Downloading \(model(id)?.title ?? id) · \(Int(f * 100))%"
        }
        if phases.values.contains(.preparing) { return "Preparing model for this device…" }
        if let m = model(activeModel) { return autoTranscribe ? "Transcribes new recordings · \(m.title)" : "Model: \(m.title) · manual" }
        return "No model downloaded"
    }

    var busy: Bool { current != nil }

    static func bytes(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }

    /// The actual reason, in words a person can act on.
    static func reason(_ e: Error) -> String {
        let s = "\(e)".lowercased()
        if s.contains("memory") { return "The speech model ran out of memory. Close other apps, or switch to a smaller model." }
        if s.contains("noaudio") || s.contains("no audio") { return "The audio file is missing or couldn’t be read." }
        if s.contains("space") { return "Your Mac is out of disk space." }
        return "The speech model stopped with an error. Try again, or switch to a smaller model."
    }

    static func short(_ e: Error) -> String {
        let s = "\(e)"
        return s.count > 160 ? String(s.prefix(160)) + "…" : s
    }

    #if os(iOS)
    static let deviceName = "iPhone"
    #else
    static let deviceName = "Mac"
    #endif
}
