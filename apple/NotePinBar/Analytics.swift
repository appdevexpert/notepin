import Foundation
import PostHog

/// Anonymous product analytics: which features are used, never what is in a recording.
/// Events carry no audio, transcript text, titles, questions, Plaud details or file names.
/// Off when the user turns it off in Settings › About, and in builds without a project key.
enum Analytics {
    private static let keyName = "NPPostHogKey"
    static let enabledKey = "analytics.enabled"

    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            guard configured else { return }
            if newValue { PostHogSDK.shared.optIn() } else { PostHogSDK.shared.optOut() }
        }
    }

    private static var configured = false

    static func start() {
        guard let key = Bundle.main.object(forInfoDictionaryKey: keyName) as? String, key.hasPrefix("phc_") else { return }
        let c = PostHogConfig(apiKey: key, host: "https://us.i.posthog.com")
        c.captureApplicationLifecycleEvents = true
        c.captureScreenViews = false
        c.personProfiles = .never
        c.sendFeatureFlagEvent = false
        c.preloadFeatureFlags = false
        PostHogSDK.shared.setup(c)
        configured = true
        if !isEnabled { PostHogSDK.shared.optOut() }
        PostHogSDK.shared.register(["app_version": AppConfig.version,
                                    "os_version": ProcessInfo.processInfo.operatingSystemVersionString,
                                    "build": AppConfig.licenseRequired ? "release" : "source"])
    }

    static func track(_ event: String, _ props: [String: Any] = [:]) {
        guard configured, isEnabled else { return }
        PostHogSDK.shared.capture(event, properties: props)
    }

    static func screen(_ name: String) { track("screen_viewed", ["screen": name]) }
}
