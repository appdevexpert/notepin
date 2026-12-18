import AppKit
import PlaudInsights
import PlaudKit
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, pin, transcription, ai, license, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: return "General"
        case .pin: return "Pin"
        case .transcription: return "Transcription"
        case .ai: return "AI"
        case .license: return "License"
        case .about: return "About"
        }
    }
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .pin: return "waveform"
        case .transcription: return "text.bubble"
        case .ai: return "sparkles"
        case .license: return "key"
        case .about: return "info.circle"
        }
    }
    static var visible: [SettingsSection] { AppConfig.licenseRequired ? allCases : allCases.filter { $0 != .license } }
}

enum Place: Equatable {
    case recordings, actionItems, digest
}

/// Window state: where the user is, what's selected, which side panel shows.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var place: Place = .recordings { didSet { if place != oldValue { Analytics.screen("\(place)") } } }
    /// Non-nil while Settings replace the library.
    @Published var settings: SettingsSection? { didSet { if let s = settings, s != oldValue { Analytics.screen("settings_\(s.rawValue)") } } }
    @Published var selected: UInt32?
    @Published var query = ""
    @Published var focusSearch = 0
    /// Recordings whose right-hand pane shows the chat instead of the notes.
    @Published var chatShown: Set<UInt32> = []
    @Published var renaming: UInt32?
    @Published var confirmDelete: UInt32?
    @Published var exporting: UInt32?
    @Published var digestDay: String = Days.key(Date())
    /// Line in the transcript to jump to when search opens a recording.
    @Published var reveal: Double?

    @Published var requestMainWindow = false
    @Published var requestSetupWindow = false
    @Published var requestPanelPreview = false
    @Published var pendingLicenseKey: String?
    @Published var setupSkippedPin: Bool { didSet { UserDefaults.standard.set(setupSkippedPin, forKey: "setup.skippedPin") } }
    @Published var setupDone: Bool { didSet { UserDefaults.standard.set(setupDone, forKey: "setup.done") } }

    private init() {
        setupSkippedPin = UserDefaults.standard.bool(forKey: "setup.skippedPin")
        // Anyone who already had keys before this version has done setup.
        setupDone = UserDefaults.standard.bool(forKey: "setup.done") || KeyStore.load() != nil
    }

    var needsSetup: Bool { !License.shared.unlocked || (!setupDone && !setupSkippedPin) }

    func openSettings(_ s: SettingsSection?) { settings = s ?? settings ?? .general }
    func closeSettings() { settings = nil }

    func open(_ session: UInt32, at: Double? = nil) {
        settings = nil
        place = .recordings
        selected = session
        if let at { reveal = at; Player.shared.play(session: session, from: at) }
    }

    func showChat(_ s: UInt32, _ on: Bool) { if on { chatShown.insert(s) } else { chatShown.remove(s) } }
}

extension RecordingStore.Item {
    var duration: String {
        guard let s = entry.seconds else { return "" }
        let m = Int((s / 60).rounded())
        return m < 1 ? "\(Int(s)) s" : "\(m) min"
    }
}

/// Library helpers shared by the sidebar, search, menu panel and digest.
@MainActor
enum Library {
    static func title(_ item: RecordingStore.Item) -> String {
        let ins = InsightsController.shared.insights(item)
        if let t = ins.displayTitle, !t.isEmpty { return t }
        if TranscriptionController.shared.current == item.session || TranscriptionController.shared.isQueued(item) || !item.hasTranscript {
            return "New recording"
        }
        return "Recording"
    }

    static func meta(_ item: RecordingStore.Item) -> String {
        "\(item.started.formatted(date: .omitted, time: .shortened)) · \(item.duration)"
    }

    static func dayTitle(_ key: String) -> String {
        guard let d = Days.date(key) else { return key }
        if Calendar.current.isDateInToday(d) { return "Today" }
        if Calendar.current.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    /// "11:58" style, without AM/PM, for tight spots.
    static func clock(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "h:mm"; return f.string(from: d)
    }

    /// "Today", "Yesterday", "Mon 7 Dec".
    static func shortDay(_ d: Date) -> String {
        if Calendar.current.isDateInToday(d) { return "Today" }
        if Calendar.current.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    static func longDate(_ d: Date) -> String {
        d.formatted(.dateTime.weekday(.wide).day().month(.wide)) + ", " + d.formatted(date: .omitted, time: .shortened)
    }

    /// Recordings grouped by day, newest first.
    static func days(_ items: [RecordingStore.Item]) -> [(String, [RecordingStore.Item])] {
        var order: [String] = []
        var map: [String: [RecordingStore.Item]] = [:]
        for i in items {
            if map[i.dayKey] == nil { order.append(i.dayKey) }
            map[i.dayKey, default: []].append(i)
        }
        return order.map { ($0, map[$0]!) }
    }

    struct Hit: Identifiable { let item: RecordingStore.Item; let at: Double?; let snippet: String; var id: UInt32 { item.session } }

    /// Titles first, then words in transcripts. Each hit shows the words around the match.
    static func search(_ q: String, in items: [RecordingStore.Item]) -> [Hit] {
        let needle = q.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return [] }
        var hits: [Hit] = []
        for i in items {
            let title = Self.title(i)
            if let seg = i.transcript?.segments.first(where: { $0.text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil }) {
                hits.append(Hit(item: i, at: seg.start, snippet: "\(Stamp.clock(seg.start)) · “\(seg.text.trimmingCharacters(in: .whitespaces))”"))
            } else if title.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil {
                hits.append(Hit(item: i, at: nil, snippet: meta(i)))
            }
        }
        return hits
    }
}
