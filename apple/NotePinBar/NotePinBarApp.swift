import AppKit
import PlaudInsights
import PlaudKit
import SwiftUI

@main
struct NotePinBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var sync = SyncController.shared
    @StateObject private var tx = TranscriptionController.shared
    @StateObject private var ai = InsightsController.shared
    @StateObject private var app = AppModel.shared
    @StateObject private var license = License.shared
    @StateObject private var player = Player.shared
    @StateObject private var updates = Updates.shared

    var body: some Scene {
        MenuBarExtra {
            MenuPanel()
                .environmentObject(sync).environmentObject(tx).environmentObject(ai)
                .environmentObject(app).environmentObject(license).environmentObject(updates)
        } label: {
            MenuBarIcon().environmentObject(sync).environmentObject(tx).environmentObject(license)
        }
        .menuBarExtraStyle(.window)

        Window("NotePin", id: "main") {
            MainWindow()
                .environmentObject(sync).environmentObject(tx).environmentObject(ai)
                .environmentObject(app).environmentObject(license).environmentObject(player).environmentObject(updates)
                .frame(minWidth: 1000, minHeight: 620)
                .background(WindowAccessor { AppDelegate.track($0, id: "main") })
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 760)
        .commands { AppCommands(app: app, sync: sync, updates: updates) }

        Window("Set Up NotePin", id: "setup") {
            SetupWindow()
                .environmentObject(sync).environmentObject(tx).environmentObject(ai)
                .environmentObject(app).environmentObject(license)
                .frame(width: 820, height: 488) // + 32pt hidden title bar = 520; SetupWindow extends up into it
                .background(WindowAccessor { AppDelegate.track($0, id: "setup") })
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)

        #if DEBUG
        // Debug only: the menu bar panel in a normal window, for UI tests (notepin://debug-panel).
        Window("Panel Preview", id: "panel-preview") {
            MenuPanel()
                .environmentObject(sync).environmentObject(tx).environmentObject(ai)
                .environmentObject(app).environmentObject(license).environmentObject(updates)
        }
        .windowResizability(.contentSize)
        #endif
    }
}

/// The NotePin menu while a window is open: Settings… ⌘, opens Settings inside the main window.
struct AppCommands: Commands {
    @ObservedObject var app: AppModel
    @ObservedObject var sync: SyncController
    @ObservedObject var updates: Updates
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About NotePin") { app.openSettings(.about); openWindow(id: "main") }
            Button("Check for Updates…") { updates.checkNow() }
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { app.openSettings(nil); openWindow(id: "main") }.keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button("Sync Now") { sync.syncNow() }.keyboardShortcut("s", modifiers: [.command, .shift])
        }
        CommandGroup(after: .textEditing) {
            Button("Find in Recordings") { app.focusSearch &+= 1 }.keyboardShortcut("f")
        }
        CommandMenu("Recording") {
            let item = current
            Button("Rename…") { if let i = item { app.place = .recordings; app.renaming = i.session } }
                .disabled(item == nil)
            Button("Export Transcript…") { app.exporting = item?.session }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(item?.hasTranscript != true)
            Button("Export Audio…") { if let i = item { Export.saveAudio(i) } }
                .disabled(item?.playableURL == nil)
            Button("Show in Finder") { if let i = item { NSWorkspace.shared.activateFileViewerSelecting([i.playableURL ?? i.folder]) } }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(item == nil)
            Divider()
            Button("Delete from Mac…") {
                // ⌘⌫ in a text field keeps its normal meaning (delete to start of line).
                if let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.isEditable {
                    tv.deleteToBeginningOfLine(nil); return
                }
                app.confirmDelete = item?.session
            }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(item == nil)
        }
    }

    /// The open recording, only while the library shows one (not in Settings or while typing a new title).
    private var current: RecordingStore.Item? {
        guard app.settings == nil, app.place == .recordings, app.renaming == nil, let s = app.selected else { return nil }
        return sync.items.first { $0.session == s }
    }
}

/// Grabs the NSWindow behind a SwiftUI scene.
struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { if let w = v.window { onWindow(w) } }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private static var windows: [String: NSWindow] = [:]
    private static var observers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ n: Notification) {
        #if DEBUG
        // UI tests: `-debugAppearance dark` renders the app in dark mode without touching the system setting.
        if let a = UserDefaults.standard.string(forKey: "debugAppearance") {
            NSApp.appearance = NSAppearance(named: a == "dark" ? .darkAqua : .aqua)
        }
        #endif
        Analytics.start()
        Analytics.track("app_opened")
        License.shared.revalidate()
        Updates.shared.start()
        MainActor.assumeIsolated {
            // First launch, or setup not finished: show the setup window.
            if AppModel.shared.needsSetup { AppModel.shared.requestSetupWindow = true }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated { AppModel.shared.requestMainWindow = true }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        // notepin://activate?key=… from the license email's Activate button.
        for u in urls where u.scheme == "notepin" {
            #if DEBUG
            if u.host == "debug-panel" { MainActor.assumeIsolated { AppModel.shared.requestPanelPreview = true }; continue }
            #endif
            let key = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "key" }?.value
            MainActor.assumeIsolated {
                AppModel.shared.pendingLicenseKey = key
                AppModel.shared.requestSetupWindow = true
            }
        }
    }

    /// Dock icon and the normal Mac menu only while a window is open; menu bar only otherwise.
    static func track(_ w: NSWindow, id: String) {
        guard windows[id] !== w else { return }
        windows[id] = w
        if id == "main" {
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = false
            w.setFrameAutosaveName("NotePinMain")
        }
        if id == "setup" {
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.styleMask.insert(.fullSizeContentView)
            w.center()
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            DispatchQueue.main.async { updatePolicy(closing: w) }
        })
        updatePolicy(closing: nil)
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    private static func updatePolicy(closing: NSWindow?) {
        let open = windows.values.contains { $0 !== closing && $0.isVisible }
        let want: NSApplication.ActivationPolicy = open ? .regular : .accessory
        if NSApp.activationPolicy() != want { NSApp.setActivationPolicy(want) }
        if open { NSApp.activate(ignoringOtherApps: true) }
    }
}
