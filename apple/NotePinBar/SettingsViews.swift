import AppKit
import PlaudInsights
import PlaudKit
import PlaudTranscribe
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

// MARK: sidebar (replaces the library sidebar while Settings are open)

struct SettingsSidebar: View {
    let section: SettingsSection
    @EnvironmentObject var app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 44)
            BackRow { app.closeSettings() }
            Text("Settings").t(11, OP.mid, .semibold).padding(.horizontal, 9).padding(.top, 14).padding(.bottom, 6)
            VStack(spacing: 1) {
                ForEach(SettingsSection.visible) { s in
                    NavRow(symbol: s.symbol, title: s.title, count: nil, on: s == section) { app.settings = s }
                }
            }
            Spacer()
            PinStatusRow()
        }
        .padding(.horizontal, 10).padding(.bottom, 12)
        .background(OP.side)
    }

    private struct BackRow: View {
        let action: () -> Void
        @State private var hover = false
        var body: some View {
            Button(action: action) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold)).foregroundStyle(OP.mid)
                    Text("Library").t(13, OP.mid, .medium)
                    Spacer()
                    Text("esc").t(11, OP.mid)
                }
                .padding(.horizontal, 8).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 7).fill(hover ? OP.hover : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hover = $0 }
        }
    }
}

struct SettingsPane: View {
    let section: SettingsSection
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(section.title).t(24, OP.ink, .bold)
                switch section {
                case .general: GeneralSettings()
                case .pin: PinSettings()
                case .transcription: TranscriptionSettings()
                case .ai: AISettings()
                case .license: LicenseSettings()
                case .about: AboutSettings()
                }
            }
            .frame(width: 620, alignment: .leading)
            .padding(.leading, 64).padding(.top, 44).padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
    }
}

/// Pop-up menu styled like the design (h30, rounded 8, chevrons).
struct NPPopup<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var selection: T
    var disabled: Set<T> = []
    var body: some View {
        Menu {
            ForEach(options, id: \.0) { o in
                Button { selection = o.0 } label: {
                    if o.0 == selection { Label(o.1, systemImage: "checkmark") } else { Text(o.1) }
                }
                .disabled(disabled.contains(o.0))
            }
        } label: {
            Text(options.first { $0.0 == selection }?.1 ?? "").t(13, OP.ink)
                .padding(.trailing, 19)
                .overlay(alignment: .trailing) {
                    Text(Image(systemName: "chevron.up.chevron.down")).font(.system(size: 10, weight: .semibold)).foregroundStyle(OP.mid)
                }
            .padding(.horizontal, 11).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8).fill(OP.field))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(OP.fieldLine))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }
}

/// Confirmation box over the window (5.11, 5.12, delete).
struct ConfirmOverlay: View {
    let icon: String
    let title: String
    let message: String
    let confirm: String
    @Binding var shown: Bool
    var busy = false
    var problem: String?
    let action: () -> Void
    var body: some View {
        if shown {
            ZStack {
                Color.black.opacity(0.25).ignoresSafeArea().onTapGesture { shown = false }
                VStack(spacing: 12) {
                    Image(systemName: icon).font(.system(size: 26)).foregroundStyle(OP.ink)
                    Text(title).t(15, OP.ink, .semibold).multilineTextAlignment(.center)
                    Text(message).t(13, OP.mid, lh: 19).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    if let problem { Text(problem).t(12, OP.bad, lh: 17).multilineTextAlignment(.center) }
                    HStack(spacing: 8) {
                        Button("Cancel") { shown = false }.buttonStyle(.np).keyboardShortcut(.cancelAction)
                        Button(confirm, action: action).buttonStyle(.npPrimary).keyboardShortcut(.defaultAction).disabled(busy)
                    }.padding(.top, 4)
                }
                .padding(22).frame(width: 320)
                .background(RoundedRectangle(cornerRadius: 14).fill(OP.paper).shadow(color: .black.opacity(0.3), radius: 30, y: 20))
            }
        }
    }
}

struct NPToggle: View {
    @Binding var on: Bool
    var body: some View { Toggle("", isOn: $on).toggleStyle(NPToggleStyle()).labelsHidden() }
}

// MARK: 5.1 General

struct GeneralSettings: View {
    @EnvironmentObject var sync: SyncController
    @State private var login = SMAppService.mainApp.status == .enabled
    @AppStorage("sync.minutes") private var minutes = 15
    @AppStorage("notify.new") private var notify = true

    var body: some View {
        Group2(label: "Syncing") {
            SRow(title: "Open at login", subtitle: "So new recordings arrive by themselves") {
                NPToggle(on: Binding(get: { login }, set: { v in
                    do { if v { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch {}
                    login = SMAppService.mainApp.status == .enabled
                    Analytics.track("open_at_login", ["on": login])
                }))
            }
            SRow(title: "Sync automatically", subtitle: "Whenever the pin is near your Mac") { NPToggle(on: $sync.autoSync) }
            SRow(title: "Check every") {
                NPPopup(options: [(5, "5 minutes"), (15, "15 minutes"), (30, "30 minutes"), (60, "Hour")],
                        selection: Binding(get: { minutes }, set: { minutes = $0; sync.intervalChanged() }))
            }
            SRow(title: "Notify me about new recordings") {
                NPToggle(on: Binding(get: { notify }, set: { notify = $0; if $0 { Notifier.requestPermission() } }))
            }
        }
        Group2(label: "Files") {
            SRow(title: "Recordings folder", subtitle: Self.pretty(sync.folder)) {
                HStack(spacing: 8) {
                    Button("Show") { NSWorkspace.shared.open(sync.folder) }.buttonStyle(.np)
                    Button("Change…") { change() }.buttonStyle(.np)
                }
            }
        }
        .onAppear { login = SMAppService.mainApp.status == .enabled }
    }

    static func pretty(_ u: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var p = u.path
        if p.hasPrefix(home + "/") { p.removeFirst(home.count + 1) }
        return p.split(separator: "/").joined(separator: " / ")
    }

    private func change() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = "Use This Folder"
        NSApp.activate(ignoringOtherApps: true)
        if p.runModal() == .OK, let u = p.url { sync.setFolder(u) }
    }
}

// MARK: 5.2 Pin

struct PinSettings: View {
    @EnvironmentObject var sync: SyncController
    @EnvironmentObject var app: AppModel
    @State private var forget = false
    @State private var message: String?

    var body: some View {
        if let k = sync.keys {
            Group2 {
                SRow(icon: "checkmark.circle", iconColor: OP.good, title: "NotePin \(k.maskedSerial)", subtitle: synced) {
                    if let b = sync.battery { Text("\(b.percent)% battery").t(12, OP.mid) }
                }
                SRow(title: "Unlock key", subtitle: message ?? "Saved on this Mac") {
                    HStack(spacing: 8) {
                        Button("Save a Copy…") { saveCopy(k) }.buttonStyle(.np)
                        Button("Replace…") { replace() }.buttonStyle(.np)
                    }
                }
            }
            Group2 {
                SRow(icon: "exclamationmark.triangle", iconColor: OP.warn, title: "Turn off firmware updates in the Plaud app",
                     subtitle: "A Plaud update could stop your pin from syncing here.")
            }
            Group2 {
                SRow(title: "Forget this pin", subtitle: "Removes the key from this Mac. Recordings stay.") {
                    Button("Forget…") { forget = true }.buttonStyle(.np)
                }
            }
            .modifier(WindowOverlay(shown: forget) {
                ConfirmOverlay(icon: "waveform", title: "Forget this pin?",
                               message: "This Mac can’t sync until you connect a pin again. Nothing is deleted from the pin or this Mac.",
                               confirm: "Forget Pin", shown: $forget) {
                    sync.forgetKeys(); forget = false; app.setupDone = false; app.setupSkippedPin = true
                    Analytics.track("pin_forgotten")
                }
            })
        } else {
            Group2 {
                SRow(icon: "antenna.radiowaves.left.and.right", title: "No pin connected", subtitle: "Takes about a minute, and you need the pin with you.") {
                    Button("Connect…") { app.setupDone = false; app.requestSetupWindow = true }.buttonStyle(.npPrimary)
                }
                SRow(title: "Have a key file?", subtitle: message ?? "From Save a Copy on another Mac") {
                    Button("Open…") { replace() }.buttonStyle(.np)
                }
            }
        }
    }

    private var synced: String {
        guard let d = sync.lastSync else { return "Not synced yet" }
        let m = Int(Date().timeIntervalSince(d) / 60)
        return m < 1 ? "Synced just now" : m < 60 ? "Synced \(m) minute\(m == 1 ? "" : "s") ago" : "Synced \(d.formatted(date: .abbreviated, time: .shortened))"
    }

    private func saveCopy(_ k: KeyBundle) {
        let p = NSSavePanel()
        p.nameFieldStringValue = "notepin-keys.json"
        p.allowedContentTypes = [.json]
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let u = p.url, let d = try? k.fileData() else { return }
        do {
            try d.write(to: u, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path)
            message = "Saved. Keep the copy private: it unlocks your pin."
        } catch { message = "Couldn’t save the copy: \(error.localizedDescription)" }
    }

    private func replace() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let u = p.url else { return }
        message = sync.importKeys(from: u)
        if sync.keys != nil { app.setupDone = true }
    }
}

/// Shows content over the whole main window (alerts) from inside a settings pane.
struct WindowOverlay<O: View>: ViewModifier {
    let shown: Bool
    @ViewBuilder let overlay: () -> O
    func body(content: Content) -> some View {
        content.background(OverlayHost(shown: shown, overlay: overlay))
    }

    private struct OverlayHost: View {
        let shown: Bool
        let overlay: () -> O
        @EnvironmentObject var app: AppModel
        var body: some View {
            Color.clear.preference(key: WindowOverlayKey.self, value: shown ? WindowOverlayKey.Box(view: AnyView(overlay())) : nil)
        }
    }
}

struct WindowOverlayKey: PreferenceKey {
    struct Box: Equatable {
        let id = UUID()
        let view: AnyView
        static func == (a: Box, b: Box) -> Bool { a.id == b.id }
    }
    static var defaultValue: Box?
    static func reduce(value: inout Box?, nextValue: () -> Box?) { value = value ?? nextValue() }
}

// MARK: 5.3 Transcription

struct TranscriptionSettings: View {
    @EnvironmentObject var tx: TranscriptionController

    var body: some View {
        Group2(label: "Speech model") {
            ForEach(tx.catalog, id: \.id) { m in
                let ph = tx.phase(m.id)
                let active = tx.activeModel == m.id
                SRow(icon: active ? "checkmark.circle.fill" : "circle", iconColor: active ? OP.ink : OP.mid, title: m.title,
                     subtitle: subtitle(m, ph)) {
                    controls(m, ph, active)
                }
            }
        }
        Group2 {
            SRow(title: "Transcribe new recordings") { NPToggle(on: $tx.autoTranscribe) }
            SRow(title: "Language", subtitle: "Picking one is faster than detecting it") {
                NPPopup(options: TranscriptionController.languages.map { ($0.code, $0.code.isEmpty ? "Detect automatically" : $0.name) },
                        selection: $tx.language)
            }
        }
    }

    private func subtitle(_ m: WhisperModelInfo, _ ph: TranscriptionController.ModelPhase) -> String {
        if case .failed(let why) = ph { return "Download failed: \(why)" }
        return "\(WhisperModel.plain(m)) · \(m.megabytes) MB"
    }

    @ViewBuilder
    private func controls(_ m: WhisperModelInfo, _ ph: TranscriptionController.ModelPhase, _ active: Bool) -> some View {
        switch ph {
        case .downloading(let f):
            HStack(spacing: 12) {
                Bar(value: f).frame(width: 70)
                Button("Cancel") { tx.cancelInstall(m.id) }.buttonStyle(.np)
            }
        case .preparing:
            HStack(spacing: 12) { Bar(value: nil).frame(width: 70); Text("Preparing…").t(12, OP.mid) }
        case .ready:
            if active { Text("In use").t(12, OP.mid) }
            else {
                HStack(spacing: 8) {
                    Button("Use") { tx.use(m.id); Analytics.track("model_selected", ["model": m.title]) }.buttonStyle(.np)
                    Button("Remove") { tx.delete(m.id) }.buttonStyle(.np)
                }
            }
        case .failed:
            Button("Retry") { tx.install(m.id) }.buttonStyle(.np)
        case .absent:
            Button("Download") { tx.install(m.id); Analytics.track("model_download", ["model": m.title]) }.buttonStyle(.np)
        }
    }
}

typealias WhisperModelInfo = WhisperModel

// MARK: 5.4–5.9 AI

struct AISettings: View {
    @EnvironmentObject var ai: InsightsController
    @State private var key = ""
    @State private var keyProblem: String?
    @State private var checking = false

    private enum Choice: Hashable { case mac, plan, api, codex }

    var body: some View {
        let choice = Binding<Choice>(
            get: { ai.provider == .claudeCode ? .plan : ai.provider == .apiKey ? .api : .mac },
            set: { c in
                switch c {
                case .mac: ai.provider = .none
                case .plan: ai.provider = .claudeCode
                case .api: ai.provider = .apiKey
                case .codex: break
                }
                Analytics.track("ai_provider", ["provider": "\(c)"])
            })
        Group2 {
            SRow(title: "Write notes with") {
                NPPopup(options: [(Choice.mac, "Only on this Mac"), (.plan, "Claude subscription"), (.api, "Claude API key"), (.codex, "Codex (coming soon)")],
                        selection: choice, disabled: [.codex])
            }
            switch ai.provider {
            case .none:
                SRow(title: "On this Mac", subtitle: "Titles and one-line summaries, free and offline. Pick Claude for notes, to-dos and questions.")
            case .claudeCode:
                planRows
            case .apiKey:
                apiRows
            }
        }
        if ai.provider == .apiKey && ai.apiKeyMasked == nil {
            if let keyProblem {
                HStack(spacing: 9) {
                    Image(systemName: "exclamationmark.circle.fill").font(.system(size: 16)).foregroundStyle(OP.bad)
                    Text(keyProblem).t(13, OP.bad)
                }
            }
            HStack(spacing: 8) {
                Spacer()
                if keyProblem != nil { Button("Open Console") { openConsole() }.buttonStyle(.np) }
                Button(checking ? "Checking…" : "Check and Save") { save() }.buttonStyle(.npPrimary).disabled(key.isEmpty || checking)
            }
        } else if ai.provider == .claudeCode, case .missing = ai.cli {
            Group2 {
                SRow(title: "Rather not install it?", subtitle: "Use an API key and pay per use") {
                    Button("Use API Key") { ai.provider = .apiKey }.buttonStyle(.np)
                }
            }
        } else {
            Group2(label: "Automatically") {
                SRow(title: "Write notes for new recordings", subtitle: "Sends the transcript text, never the audio") { NPToggle(on: $ai.autoSummary) }
                SRow(title: "Write titles", subtitle: "On this Mac, free and offline") { NPToggle(on: $ai.autoTitles) }
            }
        }
        if let r = ai.testResult, ai.provider != .none {
            Text(r).t(12, r.hasPrefix("Connected") ? OP.good : OP.mid, lh: 17)
        }
    }

    @ViewBuilder private var planRows: some View {
        switch ai.cli {
        case .checking:
            SRow(title: "Checking Claude Code…") { ProgressView().controlSize(.small) }
        case .missing:
            SRow(icon: "exclamationmark.triangle", iconColor: OP.warn, title: "Claude Code isn’t installed",
                 subtitle: "It’s how this app uses your Claude plan. Install it and sign in.") {
                Button("Get Claude Code") { NSWorkspace.shared.open(URL(string: "https://claude.com/claude-code")!) }.buttonStyle(.npPrimary)
            }
            SRow(title: "Already done?") { Button("Check Again") { ai.refreshCLI() }.buttonStyle(.np) }
        case .found(let s) where !s.loggedIn:
            SRow(icon: "exclamationmark.triangle", iconColor: OP.warn, title: "Claude Code is signed out",
                 subtitle: "Open Terminal, type claude, and sign in with your Claude account.") {
                Button("Open Terminal") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")) }.buttonStyle(.npPrimary)
            }
            SRow(title: "Already done?") { Button("Check Again") { ai.refreshCLI() }.buttonStyle(.np) }
        case .found:
            SRow(icon: "checkmark.circle", iconColor: OP.good, title: "Signed in", subtitle: "Through Claude Code on this Mac") {
                Button("Test") { ai.test() }.buttonStyle(.np)
            }
            modelRow
        }
    }

    @ViewBuilder private var apiRows: some View {
        if let m = ai.apiKeyMasked {
            SRow(icon: "checkmark.circle", iconColor: OP.good, title: "API key", subtitle: "\(m) · saved in your Mac’s Keychain") {
                HStack(spacing: 8) {
                    Button("Test") { ai.test() }.buttonStyle(.np)
                    Button("Remove") { ai.removeAPIKey() }.buttonStyle(.np)
                }
            }
            modelRow
        } else {
            SRow(title: "API key", subtitle: "Saved in your Mac’s Keychain") {
                SecureField("sk-ant-…", text: $key)
                    .textFieldStyle(.plain).font(.system(size: 13, design: .monospaced))
                    .padding(.horizontal, 10).frame(width: 210, height: 32)
                    .background(RoundedRectangle(cornerRadius: 8).fill(OP.field))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(keyProblem != nil ? OP.bad : OP.ink, lineWidth: 1.5))
                    .onSubmit(save)
                    .onChange(of: key) { _, _ in keyProblem = nil }
            }
            if keyProblem == nil {
                SRow(title: "No key yet?", subtitle: "Make one in the Claude Console. You pay Anthropic for what you use.") {
                    Button("Open Console") { openConsole() }.buttonStyle(.np)
                }
            }
        }
    }

    private var modelRow: some View {
        SRow(title: "Model") {
            NPPopup(options: ClaudeModel.all.map { ($0.id, "Claude \($0.title)") }, selection: $ai.model)
        }
    }

    private func openConsole() { NSWorkspace.shared.open(URL(string: "https://console.anthropic.com/settings/keys")!) }

    private func save() {
        checking = true
        Task {
            let r = await ai.saveAPIKey(key)
            checking = false
            if let r {
                keyProblem = r.contains("sk-ant-") ? r : "Anthropic didn’t accept this key. Check it, or make a new one."
                Analytics.track("api_key_failed")
            } else {
                key = ""; keyProblem = nil
                Analytics.track("api_key_saved")
            }
        }
    }
}

// MARK: 5.10–5.11 License

struct LicenseSettings: View {
    @EnvironmentObject var license: License
    @State private var remove = false
    @State private var busy = false
    @State private var problem: String?
    @State private var copied = false

    var body: some View {
        Group2 {
            if case .active(let masked) = license.state {
                SRow(icon: "checkmark.circle", iconColor: OP.good, title: "Active on this Mac", subtitle: masked) {
                    Button(copied ? "Copied" : "Copy Key") { if let k = license.key { Clip.copy(k); copied = true } }.buttonStyle(.np)
                }
            } else {
                SRow(icon: "key", title: "No license on this Mac", subtitle: "Enter the key from your purchase email.")
            }
            SRow(title: "One license, one Mac", subtitle: "Yours for good, with updates")
        }
        Group2 {
            SRow(title: "Moving to a new Mac?", subtitle: "Remove it here first, then enter your key there.") {
                Button("Remove from This Mac…") { problem = nil; remove = true }.buttonStyle(.np)
            }
        }
        Group2 {
            SRow(title: "Need another license?", subtitle: "For a second Mac or a friend") {
                Button { NSWorkspace.shared.open(AppConfig.buyURL); Analytics.track("buy_clicked", ["from": "settings"]) } label: {
                    Text("Buy, $9.99").t(13, OP.ink, .medium).underline()
                }.buttonStyle(.plain)
            }
        }
        .modifier(WindowOverlay(shown: remove) {
            ConfirmOverlay(icon: "key", title: "Remove the license from this Mac?",
                           message: "The app stops working here until you enter a key. Your recordings and transcripts stay.",
                           confirm: busy ? "Removing…" : "Remove License", shown: $remove, busy: busy, problem: problem) {
                busy = true
                Task {
                    let ok = await license.deactivate()
                    busy = false
                    if ok { remove = false; AppModel.shared.closeSettings(); AppModel.shared.requestSetupWindow = true }
                    else { problem = "Can’t reach the license server. Nothing was changed." }
                }
            }
        })
    }
}

// MARK: 5.13 About

struct AboutSettings: View {
    @EnvironmentObject var updates: Updates
    @EnvironmentObject var sync: SyncController
    @AppStorage(Analytics.enabledKey) private var analytics = true

    var body: some View {
        HStack(spacing: 16) {
            Logo(size: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text("NotePin \(AppConfig.version)").t(18, OP.ink, .bold)
                Text(updates.readyVersion.map { "Version \($0) is ready to install" } ?? (updates.available ? "You have the latest version" : "Built from source")).t(13, OP.mid)
            }
        }
        if updates.available {
            Group2 {
                SRow(title: "Install updates automatically") { NPToggle(on: $updates.automatic) }
                SRow(title: "Check for updates") { Button("Check Now") { updates.checkNow() }.buttonStyle(.np) }
            }
        }
        Group2 {
            SRow(title: "Share anonymous usage", subtitle: "Which screens and features are used. Never recordings, transcripts, names or keys.") {
                NPToggle(on: Binding(get: { analytics }, set: { v in Analytics.isEnabled = v; analytics = v }))
            }
        }
        Group2 {
            SRow(title: "Source code", subtitle: "Free to read and build yourself (GPL-3.0)") {
                Button { NSWorkspace.shared.open(AppConfig.sourceURL) } label: { Text("View on GitHub").t(13, OP.ink, .medium).underline() }.buttonStyle(.plain)
            }
            SRow(title: "Something not working?", subtitle: "The log never contains keys or transcripts") {
                Button("Show Log") { NSWorkspace.shared.activateFileViewerSelecting([sync.logURL]) }.buttonStyle(.np)
            }
        }
        Text("An independent app. Not made or endorsed by Plaud.").t(12, OP.mid)
    }
}

extension WhisperModel {
    /// Plain words for the three models (design 1.8 / 5.3).
    static func plain(_ m: WhisperModel) -> String {
        switch m.title {
        case "Best accuracy": return "Accents, noise and mixed languages"
        case "Balanced": return "Good on clear speech"
        case "Fast": return "Quickest, but misses more words"
        default: return m.detail
        }
    }
}
