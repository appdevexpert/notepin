import AppKit
import PlaudKit
import PlaudTranscribe
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// First-run window: License → Plaud account → Your pin → Speech model → First recordings (1.3–1.17).
/// A finished step moves on by itself.
struct SetupWindow: View {
    @EnvironmentObject var sync: SyncController
    @EnvironmentObject var tx: TranscriptionController
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var license: License
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openWindow) private var openWindow

    enum Step: Int, CaseIterable { case license, plaud, pin, model, first }
    static let names = ["License", "Plaud account", "Your pin", "Speech model", "First recordings"]

    @State private var step: Step = .license

    var body: some View {
        HStack(spacing: 0) {
            rail
            Group {
                switch step {
                case .license: LicenseStep { advance(from: .license) }
                case .plaud: PlaudStep { advance(from: .plaud) }
                case .pin: PinStep(back: { step = .plaud }, done: { advance(from: .pin) }, skip: skipPin)
                case .model: ModelStep(back: { step = .pin }) { advance(from: .model) }
                case .first: FirstStep { finish() }
                }
            }
            .frame(width: 560)
            .frame(maxHeight: .infinity)
            .background(OP.paper)
        }
        .frame(width: 820)
        .frame(maxHeight: .infinity)
        .ignoresSafeArea()
        .onAppear { step = firstStep(); Analytics.track("setup_started", ["step": Self.names[step.rawValue]]) }
        .onChange(of: step) { _, s in Analytics.track("setup_step", ["step": Self.names[s.rawValue]]) }
        .onChange(of: license.unlocked) { _, u in if !u { step = .license } }
    }

    private func firstStep() -> Step {
        #if DEBUG
        // UI tests: `-debugSetupStep 1…4` opens a given step on a Mac that is already set up.
        let forced = UserDefaults.standard.integer(forKey: "debugSetupStep")
        if forced > 0, let s = Step(rawValue: forced) { return s }
        #endif
        if !license.unlocked { return .license }
        if sync.keys == nil { return .plaud }
        if tx.activeModel == nil && !tx.anyInstalling { return .model }
        return .first
    }

    private func advance(from s: Step) {
        switch s {
        case .license:
            // A new key after a removed license goes straight back to the library.
            if sync.keys != nil && app.setupDone { finish() } else { step = sync.keys == nil ? .plaud : .model }
        case .plaud: step = .pin
        case .pin: step = (tx.activeModel == nil && !tx.anyInstalling) ? .model : .first
        case .model: step = .first
        case .first: finish()
        }
    }

    private func skipPin() {
        app.setupSkippedPin = true
        Analytics.track("setup_pin_skipped")
        step = (tx.activeModel == nil && !tx.anyInstalling) ? .model : .first
    }

    private func finish() {
        if sync.keys != nil { app.setupDone = true }
        Analytics.track("setup_finished", ["pin": sync.keys != nil])
        openWindow(id: "main")
        dismissWindow(id: "setup")
    }

    private var rail: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 30)
            HStack(spacing: 11) {
                Logo(size: 40)
                Text("NotePin").t(18, .white, .semibold)
            }
            .padding(.top, 34).padding(.bottom, 34)
            VStack(alignment: .leading, spacing: 18) {
                ForEach(Step.allCases, id: \.self) { s in
                    let now = s == step, done = s.rawValue < step.rawValue
                    HStack(spacing: 11) {
                        ZStack {
                            Circle().fill(now ? OP.led : Color(white: 0.1))
                            Circle().strokeBorder(now ? OP.led : done ? Color(white: 0.1) : Color(red: 0.43, green: 0.43, blue: 0.41))
                            if done { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(OP.led) }
                            else { Text("\(s.rawValue + 1)").font(.sf(11, .semibold)).foregroundStyle(now ? Color(white: 0.1) : Color(red: 0.65, green: 0.65, blue: 0.62)) }
                        }
                        .frame(width: 20, height: 20)
                        Text(Self.names[s.rawValue]).font(.sf(14, now ? .semibold : .regular))
                            .foregroundStyle(now ? .white : Color(red: 0.65, green: 0.65, blue: 0.62))
                    }
                }
            }
            Spacer()
        }
        .padding(.horizontal, 22).padding(.bottom, 22)
        .frame(width: 260, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(Color(red: 0.102, green: 0.102, blue: 0.094))
        .environment(\.colorScheme, .dark)
    }
}

/// Layout shared by every step: heading, body, buttons along the bottom.
struct StepLayout<Body: View, Left: View, Right: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var content: Body
    @ViewBuilder var left: Left
    @ViewBuilder var right: Right
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(title).font(.sf(26, .bold)).tracking(-0.3).foregroundStyle(OP.ink)
                    Text(subtitle).t(14, OP.mid, lh: 21).fixedSize(horizontal: false, vertical: true)
                }
                content
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                left
                Spacer()
                right
            }
            .frame(height: 32)
        }
        .padding(.horizontal, 48).padding(.top, 64).padding(.bottom, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct LinkButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { Text(title).t(13, OP.ink, .medium).underline() }.buttonStyle(.plain)
    }
}

/// Grey box of explanation rows (1.4, 1.9, 1.11, 1.15, 1.16).
struct InfoBox<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .background(RoundedRectangle(cornerRadius: 10).fill(OP.side))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(OP.line))
    }
}

struct InfoRow<End: View>: View {
    let icon: String
    var iconColor: Color = OP.ink
    let title: String
    var subtitle: String?
    @ViewBuilder var end: End
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 17)).foregroundStyle(iconColor).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).t(14, OP.ink, .medium)
                if let subtitle { Text(subtitle).t(12, OP.mid, lh: 17).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            end.environment(\.rowTitle, title)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
    }
}

extension InfoRow where End == EmptyView {
    init(icon: String, iconColor: Color = OP.ink, title: String, subtitle: String? = nil) {
        self.icon = icon; self.iconColor = iconColor; self.title = title; self.subtitle = subtitle; end = EmptyView()
    }
}

// MARK: 1.3, 1.10–1.13 License

struct LicenseStep: View {
    let done: () -> Void
    @EnvironmentObject var license: License
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var sync: SyncController
    @State private var key = ""
    @State private var otherMacKeyEntry = false

    var body: some View {
        Group {
            if license.problem == .otherMac && !otherMacKeyEntry {
                otherMac
            } else if license.problem == .offline {
                StepLayout(title: "You’re offline", subtitle: "The app needs the internet once, to activate. After that it works without it.") {
                    field
                } left: { EmptyView() } right: {
                    activateButton("Try Again")
                }
            } else if license.state == .removed {
                StepLayout(title: "This license is no longer active",
                           subtitle: "It was refunded, or moved to another Mac. Your recordings and transcripts are still on this Mac.") {
                    field
                    problemLine
                } left: {
                    LinkButton(title: "Contact support") { NSWorkspace.shared.open(AppConfig.website.appendingPathComponent("support")) }
                } right: {
                    Button("Open Folder") { NSWorkspace.shared.open(sync.folder) }.buttonStyle(.np)
                    activateButton("Activate")
                }
            } else {
                StepLayout(title: "Enter your license", subtitle: "It’s in the email you got after buying.") {
                    field
                    problemLine
                } left: {
                    if license.problem != nil {
                        LinkButton(title: "Find my key") { NSWorkspace.shared.open(AppConfig.licensePage) }
                    } else {
                        LinkButton(title: "Buy a license, $9.99") { NSWorkspace.shared.open(AppConfig.buyURL); Analytics.track("buy_clicked", ["from": "setup"]) }
                    }
                } right: {
                    activateButton("Activate")
                }
            }
        }
        .onAppear {
            if let k = app.pendingLicenseKey { key = k; app.pendingLicenseKey = nil; go() }
            if license.unlocked { done() }
        }
        .onChange(of: app.pendingLicenseKey) { _, k in if let k { key = k; app.pendingLicenseKey = nil; go() } }
    }

    private var field: some View {
        HStack(spacing: 10) {
            TextField("NOTEPIN-XXXX-XXXX-XXXX-XXXX", text: $key)
                .textFieldStyle(.plain).font(.system(size: 14, design: .monospaced))
                .disabled(license.checking)
                .onSubmit(go)
                .onChange(of: key) { _, _ in if license.problem == .tooShort || license.problem == .notFound { license.problem = nil } }
            if key.isEmpty {
                LinkButton(title: "Paste") { key = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            }
        }
        .padding(.horizontal, 14).frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 10).fill(OP.field))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(bad ? OP.bad : key.isEmpty ? OP.fieldLine : OP.ink, lineWidth: key.isEmpty && !bad ? 1 : 1.5))
    }

    private var bad: Bool { license.problem == .tooShort || license.problem == .notFound || { if case .other = license.problem { return true }; return false }() }

    @ViewBuilder private var problemLine: some View {
        if let p = license.problem, p != .otherMac, p != .offline {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "exclamationmark.circle.fill").font(.system(size: 15)).foregroundStyle(OP.bad)
                Text(p.message).t(13, OP.bad, lh: 19).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func activateButton(_ title: String) -> some View {
        Button { go() } label: {
            HStack(spacing: 6) {
                if license.checking { ProgressView().controlSize(.small).tint(OP.btnText) }
                Text(license.checking ? "Checking…" : title)
            }
        }
        .buttonStyle(.npPrimary)
        .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty || license.checking)
        .keyboardShortcut(.defaultAction)
    }

    private var otherMac: some View {
        StepLayout(title: "This license is on another Mac", subtitle: "One license works on one Mac at a time. To move it here:") {
            InfoBox {
                InfoRow(icon: "laptopcomputer", title: "If you have the other Mac", subtitle: "Open Settings, then License, and choose Remove from This Mac")
                Rectangle().fill(OP.line).frame(height: 1).padding(.horizontal, 14)
                InfoRow(icon: "safari", title: "If you don’t", subtitle: "Remove it on your license page, in the browser") {
                    Button("Open Page") { NSWorkspace.shared.open(AppConfig.licensePage) }.buttonStyle(.np)
                }
            }
        } left: {
            LinkButton(title: "Buy another license") { NSWorkspace.shared.open(AppConfig.buyURL) }
        } right: {
            Button("Use Another Key") { key = ""; license.problem = nil; otherMacKeyEntry = true }.buttonStyle(.np)
            activateButton("Try Again")
        }
    }

    private func go() {
        otherMacKeyEntry = false
        Task { if await license.activate(key) { done() } }
    }
}

// MARK: 1.4, 1.5, 1.14 Plaud account

struct PlaudStep: View {
    let done: () -> Void
    @EnvironmentObject var sync: SyncController
    @EnvironmentObject var app: AppModel
    @State private var signingIn = false
    @State private var fetching = false
    @State private var noPin = false
    @State private var problem: String?

    var body: some View {
        Group {
            if noPin {
                StepLayout(title: "No pin on this account",
                           subtitle: "You’re signed in, but Plaud didn’t send a key. Check that your pin is added to this account in the Plaud app.") {
                    EmptyView()
                } left: {
                    LinkButton(title: "I have a key file") { openKeyFile() }
                } right: {
                    Button("Use Another Account") { Task { await PlaudSignIn.signOut(); noPin = false; signingIn = true } }.buttonStyle(.np)
                    Button("Try Again") { noPin = false; signingIn = true }.buttonStyle(.npPrimary)
                }
            } else {
                StepLayout(title: "Sign in to Plaud once",
                           subtitle: signingIn ? "Waiting for you to sign in…" : fetching ? "Getting your pin’s key…"
                                : "Plaud gives each account a key that unlocks its own pin. After this, the app never needs Plaud again.") {
                    if !signingIn {
                        InfoBox {
                            InfoRow(icon: "person.crop.circle", title: "You sign in on Plaud’s own page", subtitle: "This app never sees your password")
                            Rectangle().fill(OP.line).frame(height: 1).padding(.horizontal, 14)
                            InfoRow(icon: "key", title: "The key is saved on this Mac", subtitle: "In a private file, not on a server")
                        }
                    }
                    if let problem {
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: "exclamationmark.circle.fill").font(.system(size: 15)).foregroundStyle(OP.bad)
                            Text(problem).t(13, OP.bad, lh: 19).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } left: {
                    if signingIn { Button("Cancel") { signingIn = false }.buttonStyle(.np) }
                    else { LinkButton(title: "I have a key file") { openKeyFile() } }
                } right: {
                    if !signingIn {
                        Button(fetching ? "Getting Key…" : "Sign In to Plaud…") { problem = nil; signingIn = true; Analytics.track("plaud_signin_opened") }
                            .buttonStyle(.npPrimary).disabled(fetching).keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
        .overlay {
            if signingIn {
                ZStack {
                    Color.black.opacity(0.25)
                    PlaudSignInSheet(cancel: { signingIn = false }) { token in
                        signingIn = false
                        fetch(token)
                    }
                    .frame(width: 440, height: 470)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(color: .black.opacity(0.3), radius: 30, y: 20)
                    .offset(x: -130)   // centred on the whole window, not just this pane
                }
            }
        }
        .onAppear {
            #if DEBUG
            if UserDefaults.standard.integer(forKey: "debugSetupStep") == SetupWindow.Step.plaud.rawValue { return }
            #endif
            if sync.keys != nil { done() }
        }
    }

    private func fetch(_ token: String) {
        fetching = true
        Task {
            defer { fetching = false }
            var cloud = PlaudCloud(token: token)
            do {
                let bundle = try await cloud.keyBundle()
                #if DEBUG
                // UI tests on a Mac that is already set up: compare with the stored keys, never replace them.
                if UserDefaults.standard.bool(forKey: "debugDryRunKeys"), let have = sync.keys {
                    let same = [have.serial == bundle.serial, have.publicKeyPem == bundle.publicKeyPem,
                                have.privateKeyPem == bundle.privateKeyPem, have.snSignatureB64 == bundle.snSignatureB64,
                                have.bindToken == bundle.bindToken]
                    sync.append("dry run key fetch for \(bundle.maskedSerial): serial \(same[0]) public \(same[1]) private \(same[2]) signature \(same[3]) bind \(same[4])")
                    done(); return
                }
                #endif
                try sync.adopt(bundle)
                Analytics.track("plaud_key_received")
                done()
            } catch PlaudCloud.Failure.noPin {
                noPin = true
                Analytics.track("plaud_no_pin")
            } catch PlaudCloud.Failure.expired {
                await PlaudSignIn.signOut()
                problem = "Plaud’s sign-in expired. Sign in again."
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? "Couldn’t reach Plaud. Check your connection and try again."
                Analytics.track("plaud_key_failed")
            }
        }
    }

    private func openKeyFile() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        p.message = "Choose the key file you saved with Save a Copy (notepin-keys.json)."
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let u = p.url else { return }
        let msg = sync.importKeys(from: u)
        if sync.keys != nil { Analytics.track("key_file_imported"); done() } else { problem = msg }
    }
}

/// Plaud's own sign-in page. Only the `pld_ut` cookie the site sets after sign-in is read.
enum PlaudSignIn {
    static let start = URL(string: "https://web.plaud.ai/")!
    static func signOut() async {
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types)
        await store.removeData(ofTypes: types, for: records.filter { $0.displayName.contains("plaud") })
    }
}

struct PlaudSignInSheet: View {
    let cancel: () -> Void
    let token: (String) -> Void
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(OP.mid)
                Text("Plaud’s website").t(12, OP.mid)
                Spacer()
                Button("Open in Browser") { NSWorkspace.shared.open(PlaudSignIn.start) }.buttonStyle(.plain).font(.sf(12)).foregroundStyle(OP.mid)
                    .help("If Google sign-in is blocked here, sign in with email, or use a key file")
                Button(action: cancel) { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(OP.mid) }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 14).frame(height: 38)
            .background(OP.side)
            PlaudWeb(token: token)
        }
        .background(OP.paper)
    }
}

struct PlaudWeb: NSViewRepresentable {
    let token: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(token: token) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.preferences.javaScriptCanOpenWindowsAutomatically = true   // Google/Apple sign-in pop-ups
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.customUserAgent = PlaudWeb.userAgent
        web.load(URLRequest(url: PlaudSignIn.start))
        context.coordinator.startWatching()
        return web
    }

    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    func updateNSView(_ v: WKWebView, context: Context) {}

    static func dismantleNSView(_ v: WKWebView, coordinator: Coordinator) { coordinator.stop(); coordinator.closePopup() }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
        /// "Continue with Google/Apple" open a pop-up and report back to the page through window.opener.
        /// WKWebView drops pop-ups unless we create them, so host each one in a small window.
        private var popup: NSWindow?

        nonisolated func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            MainActor.assumeIsolated {
                closePopup()
                let child = WKWebView(frame: NSRect(x: 0, y: 0, width: 480, height: 640), configuration: configuration)
                child.customUserAgent = PlaudWeb.userAgent
                child.uiDelegate = self
                child.navigationDelegate = self
                NSLog("NotePin sign-in: pop-up opened for %@", navigationAction.request.url?.host ?? "?")
                let w = NSWindow(contentRect: child.frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
                w.title = "Sign in to Plaud"
                w.isReleasedWhenClosed = false
                w.contentView = child
                w.delegate = self
                if let parent = webView.window { w.center(); parent.addChildWindow(w, ordered: .above) }
                w.makeKeyAndOrderFront(nil)
                popup = w
                return child
            }
        }

        nonisolated func webViewDidClose(_ webView: WKWebView) {
            MainActor.assumeIsolated {
                NSLog("NotePin sign-in: pop-up closed by the page")
                if popup?.contentView === webView { closePopup() }
                check()
            }
        }

        nonisolated func windowWillClose(_ notification: Notification) {
            MainActor.assumeIsolated {
                if (notification.object as? NSWindow) === popup { NSLog("NotePin sign-in: pop-up closed by the user"); popup = nil }
            }
        }

        func closePopup() {
            guard let w = popup else { return }
            popup = nil
            w.parent?.removeChildWindow(w)
            w.orderOut(nil)
        }

        let token: (String) -> Void
        private var timer: Timer?
        private var done = false
        init(token: @escaping (String) -> Void) { self.token = token }

        func startWatching() {
            check()
            timer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { _ in
                MainActor.assumeIsolated { self.check() }
            }
        }

        func stop() { timer?.invalidate(); timer = nil; closePopup() }

        func check() {
            WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
                MainActor.assumeIsolated {
                    guard !self.done, let ut = cookies.first(where: { $0.name == "pld_ut" && !$0.value.isEmpty }) else { return }
                    let raw = ut.value.removingPercentEncoding ?? ut.value
                    // Skip an expired token left over from an old sign-in: the page will replace it.
                    if PlaudCloud(token: raw).isExpired { return }
                    self.done = true
                    self.stop()
                    self.token(raw)
                }
            }
        }

        nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                // Host and path only: query strings and fragments can carry sign-in tokens.
                NSLog("NotePin sign-in: %@ loaded %@%@", webView === self.popup?.contentView ? "pop-up" : "page",
                      webView.url?.host ?? "?", webView.url?.path ?? "")
                self.check()
            }
        }
    }
}

// MARK: 1.6, 1.7, 1.15, 1.16 Your pin

struct PinStep: View {
    let back: () -> Void
    let done: () -> Void
    let skip: () -> Void
    @EnvironmentObject var sync: SyncController
    @State private var started = false
    @State private var advanced = false
    @State private var waiting = false
    @State private var startedAt = Date()

    var body: some View {
        Group {
            switch sync.state {
            case .bluetoothDenied, .bluetoothOff:
                StepLayout(title: sync.state == .bluetoothOff ? "Bluetooth is off" : "Bluetooth is off for this app",
                           subtitle: "It’s the only way to reach your pin.") {
                    if sync.state == .bluetoothDenied {
                        InfoBox {
                            InfoRow(icon: "1.circle", title: "Open System Settings")
                            InfoRow(icon: "2.circle", title: "Go to Privacy & Security, then Bluetooth")
                            InfoRow(icon: "3.circle", title: "Turn on NotePin")
                        }
                    }
                } left: {
                    Button("Skip for Now", action: skip).buttonStyle(.np)
                } right: {
                    Button("Try Again") { look() }.buttonStyle(.np)
                    Button("Open System Settings") {
                        NSWorkspace.shared.open(URL(string: sync.state == .bluetoothOff
                            ? "x-apple.systempreferences:com.apple.BluetoothSettings"
                            : "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")!)
                    }.buttonStyle(.npPrimary)
                }
            case .notFound:
                StepLayout(title: "Can’t find your pin", subtitle: "Usually the Plaud app on your phone is still connected to it.") {
                    InfoBox {
                        InfoRow(icon: "iphone", title: "Force-quit the Plaud app on your phone")
                        InfoRow(icon: "hand.tap", title: "Press the pin to wake it")
                        InfoRow(icon: "bolt", title: "Charge it if it stays dark")
                    }
                } left: {
                    Button("Skip for Now", action: skip).buttonStyle(.np)
                } right: {
                    Button("Try Again") { look() }.buttonStyle(.npPrimary).keyboardShortcut(.defaultAction)
                }
            case .keyRejected:
                StepLayout(title: "Your pin didn’t unlock",
                           subtitle: "The key from this Plaud account doesn’t match the pin nearby. Sign in with the account the pin is added to.") {
                    EmptyView()
                } left: {
                    Button("Back", action: back).buttonStyle(.np)
                } right: {
                    Button("Skip for Now", action: skip).buttonStyle(.np)
                }
            default:
                StepLayout(title: "Press your pin to wake it",
                           subtitle: "Keep it near your Mac, and force-quit the Plaud app on your phone. The pin hides while that app is connected.") {
                    PinPicture()
                    HStack(spacing: 8) {
                        Image(systemName: "antenna.radiowaves.left.and.right").font(.system(size: 15)).foregroundStyle(OP.mid)
                        Text(sync.state == .recording ? "Found your pin. It’s recording, so copying waits until you stop." : "Looking for your pin…").t(13, OP.mid)
                    }
                } left: {
                    Button("Back", action: back).buttonStyle(.np)
                } right: {
                    Button("Skip for Now", action: skip).buttonStyle(.np)
                }
            }
        }
        .onAppear { look() }
        .onChange(of: sync.busy) { _, busy in
            // A quiet background sync was already running: once it ends, run this step's own visible one.
            if !busy, waiting { waiting = false; look() }
        }
        .onChange(of: sync.state) { _, s in
            guard started, !advanced, !waiting else { return }
            switch s {
            case .copying, .recording:
                advanced = true; Analytics.track("pin_found"); done()
            case .idle where !sync.busy && sync.lastSync.map({ $0 > startedAt }) == true:
                // Only a sync that actually reached the pin counts (a quiet timeout also ends idle).
                advanced = true; Analytics.track("pin_found"); done()
            default: break
            }
        }
    }

    private func look() {
        advanced = false
        started = true
        startedAt = Date()
        if sync.busy { waiting = true } else { sync.syncNow(.manual) }
    }
}

private struct PinPicture: View {
    @State private var pulse = false
    var body: some View {
        ZStack {
            ForEach(0..<3) { i in
                Circle().fill(OP.line).opacity(0.4 + Double(i) * 0.2)
                    .frame(width: CGFloat(300 - i * 80), height: CGFloat(300 - i * 80))
                    .scaleEffect(pulse ? 1 : 0.92)
                    .animation(.easeInOut(duration: 1.6).repeatForever().delay(Double(i) * 0.2), value: pulse)
            }
            PinGlyph(width: 36, height: 76)
        }
        .frame(maxWidth: .infinity).frame(height: 150)
        .clipped()
        .background(RoundedRectangle(cornerRadius: 12).fill(OP.side))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .onAppear { pulse = true }
    }
}

// MARK: 1.8 Speech model

struct ModelStep: View {
    let back: () -> Void
    let done: () -> Void
    @EnvironmentObject var tx: TranscriptionController
    @State private var choice: String?

    var body: some View {
        StepLayout(title: "Choose a speech model", subtitle: "It turns speech into text on this Mac. Your audio never leaves it.") {
            VStack(spacing: 8) {
                ForEach(tx.catalog, id: \.id) { m in
                    let on = (choice ?? tx.activeModel ?? tx.catalog.first { $0.recommended }?.id ?? tx.catalog.first?.id) == m.id
                    Button { choice = m.id } label: {
                        HStack(spacing: 12) {
                            Circle().strokeBorder(on ? OP.ink : OP.mid, lineWidth: on ? 5 : 1.25).frame(width: 16, height: 16)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.title).t(14, OP.ink, .medium)
                                Text(m.title == "Best accuracy" ? "Handles accents, noise and mixed languages" : WhisperModel.plain(m)).t(12, OP.mid, lh: 17)
                            }
                            Spacer()
                            Text(tx.phase(m.id) == .ready ? "Downloaded" : "\(m.megabytes) MB").t(12, OP.mid)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 11)
                        .background(RoundedRectangle(cornerRadius: 10).fill(OP.field))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(on ? OP.ink : OP.line, lineWidth: on ? 1.5 : 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        } left: {
            Button("Back", action: back).buttonStyle(.np)
        } right: {
            let id = choice ?? tx.activeModel ?? tx.catalog.first { $0.recommended }?.id ?? tx.catalog.first!.id
            let ready = tx.phase(id) == .ready
            Button(ready ? "Continue" : "Download") {
                if ready { tx.use(id) } else {
                    tx.install(id)
                    Analytics.track("model_download", ["model": tx.model(id)?.title ?? id, "from": "setup"])
                }
                done()
            }
            .buttonStyle(.npPrimary).keyboardShortcut(.defaultAction)
        }
    }
}

// MARK: 1.9, 1.17 First recordings

struct FirstStep: View {
    let done: () -> Void
    @EnvironmentObject var sync: SyncController
    @EnvironmentObject var tx: TranscriptionController
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var waitingForQuiet = false

    private var installing: (String, TranscriptionController.ModelPhase)? {
        tx.catalog.lazy.map { ($0.id, tx.phase($0.id)) }.first { p in
            switch p.1 { case .downloading, .preparing, .failed: return true; default: return false }
        }
    }

    var body: some View {
        let copyingDone = !sync.busy
        let failed: Bool = { if case .failed = installing?.1 { return true }; return false }()
        StepLayout(title: "Getting your recordings",
                   subtitle: failed && copyingDone ? "Copying is done. The speech model still needs to download." : "Keep the pin near your Mac until copying is done.") {
            InfoBox {
                copyRow
                if let (id, ph) = installing {
                    Rectangle().fill(OP.line).frame(height: 1).padding(.horizontal, 14)
                    modelRow(id, ph)
                }
            }
            InfoBox {
                InfoRow(icon: "power", title: "Open at login", subtitle: "So new recordings arrive by themselves") {
                    NPToggle(on: Binding(get: { login }, set: { v in
                        do { if v { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch {}
                        login = SMAppService.mainApp.status == .enabled
                    }))
                }
            }
        } left: {
            EmptyView()
        } right: {
            Button("Open Library", action: done).buttonStyle(.npPrimary).keyboardShortcut(.defaultAction)
        }
        .onAppear {
            // Open at login is on from the start: syncing only works while the app runs.
            if !UserDefaults.standard.bool(forKey: "setup.loginAsked") {
                UserDefaults.standard.set(true, forKey: "setup.loginAsked")
                try? SMAppService.mainApp.register()
                login = SMAppService.mainApp.status == .enabled
            }
            Notifier.requestPermission()
            // Show this step's own copy result, not a quiet background sync's.
            if sync.keys != nil { if sync.busy { waitingForQuiet = true } else { sync.syncNow() } }
        }
        .onChange(of: sync.busy) { _, busy in
            if !busy, waitingForQuiet { waitingForQuiet = false; sync.syncNow() }
        }
    }

    @ViewBuilder private var copyRow: some View {
        switch sync.state {
        case let .copying(i, n, f):
            InfoRow(icon: "arrow.down.circle", title: "Copying \(i) of \(n) recordings") { Bar(value: f).frame(width: 110) }
        case .connecting:
            InfoRow(icon: "arrow.down.circle", title: "Connecting to your pin…") { Bar(value: nil).frame(width: 110) }
        case .recording:
            InfoRow(icon: "record.circle", title: "Your pin is recording", subtitle: "Recordings copy when you stop it")
        case .notFound:
            InfoRow(icon: "exclamationmark.triangle", iconColor: OP.warn, title: "Can’t find your pin",
                    subtitle: "Press its button, keep it close, and quit the Plaud app on your phone.") { retry }
        case let .stopped(copied, count, _):
            InfoRow(icon: "exclamationmark.triangle", iconColor: OP.warn, title: "Copied \(copied) of \(count)",
                    subtitle: "The rest copies next time the pin is near.") { retry }
        case .bluetoothOff:
            InfoRow(icon: "exclamationmark.triangle", iconColor: OP.warn, title: "Bluetooth is off",
                    subtitle: "Turn it on in Control Center.") { retry }
        case .bluetoothDenied:
            InfoRow(icon: "exclamationmark.triangle", iconColor: OP.warn, title: "NotePin can’t use Bluetooth",
                    subtitle: "Allow it in System Settings › Privacy & Security › Bluetooth.") { retry }
        case .keyRejected:
            InfoRow(icon: "exclamationmark.triangle", iconColor: OP.bad, title: "Your pin didn’t accept the key",
                    subtitle: "Go back and sign in to Plaud again.")
        case .failed:
            InfoRow(icon: "exclamationmark.triangle", iconColor: OP.warn, title: "Copying didn’t finish",
                    subtitle: "Your recordings will copy on the next sync.") { retry }
        default:
            if sync.keys == nil {
                InfoRow(icon: "antenna.radiowaves.left.and.right", title: "No pin yet", subtitle: "Connect it later from Settings")
            } else {
                InfoRow(icon: "checkmark.circle", title: sync.items.isEmpty ? "Your pin has no recordings yet" : "\(sync.items.count) recording\(sync.items.count == 1 ? "" : "s") copied",
                        subtitle: "Your pin can go with you")
            }
        }
    }

    private var retry: some View {
        Button("Try Again") { sync.syncNow() }.buttonStyle(.np)
    }

    @ViewBuilder private func modelRow(_ id: String, _ ph: TranscriptionController.ModelPhase) -> some View {
        let m = tx.model(id)
        switch ph {
        case .downloading(let f):
            InfoRow(icon: "text.bubble", title: "Downloading the speech model", subtitle: "\(Int(f * 100))% of \(m?.megabytes ?? 0) MB") { Bar(value: f).frame(width: 110) }
        case .preparing:
            InfoRow(icon: "text.bubble", title: "Preparing the speech model", subtitle: "A minute or two, once") { Bar(value: nil).frame(width: 110) }
        case .failed:
            InfoRow(icon: "exclamationmark.triangle", iconColor: OP.warn, title: "The download stopped",
                    subtitle: "Check your connection and free space. It needs \(m?.megabytes ?? 0) MB.") {
                Button("Retry") { tx.install(id) }.buttonStyle(.np)
            }
        default: EmptyView()
        }
    }
}
