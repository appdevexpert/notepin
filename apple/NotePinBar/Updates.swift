import AppKit
import Sparkle

/// Sparkle updates. Downloads quietly; the menu panel then offers Restart (3.13). Never interrupts a sync.
@MainActor
final class Updates: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let shared = Updates()

    @Published private(set) var readyVersion: String?
    @Published var automatic: Bool = true { didSet { controller?.updater.automaticallyDownloadsUpdates = automatic; controller?.updater.automaticallyChecksForUpdates = automatic } }
    @Published private(set) var lastCheck: Date?

    private var controller: SPUStandardUpdaterController?
    private var installNow: (() -> Void)?

    /// Sparkle only runs in the signed release, where the feed key is set.
    private var enabled: Bool {
        guard let k = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String else { return false }
        return k.count > 30
    }

    func start() {
        guard enabled, controller == nil else { return }
        let c = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        controller = c
        automatic = c.updater.automaticallyDownloadsUpdates || !UserDefaults.standard.bool(forKey: "updates.chosen")
        c.updater.automaticallyChecksForUpdates = automatic
        c.updater.automaticallyDownloadsUpdates = automatic
        lastCheck = c.updater.lastUpdateCheckDate
    }

    var available: Bool { controller != nil }

    func checkNow() {
        guard let controller else {
            NSWorkspace.shared.open(AppConfig.website.appendingPathComponent("changelog"))
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
        lastCheck = Date()
    }

    func restart() {
        guard !SyncController.shared.busy else { return }
        installNow?()
    }

    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock: @escaping () -> Void) -> Bool {
        let v = item.displayVersionString
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                Updates.shared.readyVersion = v
                Updates.shared.installNow = immediateInstallationBlock
            }
        }
        return true
    }
}
