import PlaudKit
import SwiftUI

/// Pin battery from the last successful connection (cmd 9). Shows when it was read if that was a while ago,
/// because the pin is only reachable during a sync.
struct BatteryBadge: View {
    let battery: PinLink.Battery
    let at: Date?

    /// cmd 9 status byte: 1 while on the charger (confirmed), 0 off it.
    private var charging: Bool { battery.status == 1 }
    private var stale: Bool { at.map { Date().timeIntervalSince($0) > 20 * 60 } ?? true }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(battery.percent <= 20 && !charging ? Color.red : charging ? Color.green : Color.primary)
            Text("\(battery.percent)%").monospacedDigit()
            if let at, stale {
                Text("· \(at.formatted(date: Calendar.current.isDateInToday(at) ? .omitted : .abbreviated, time: .shortened))")
                    .foregroundStyle(.secondary)
            }
        }
        .help(help)
        .accessibilityLabel(help)
    }

    private var help: String {
        var s = "Pin battery \(battery.percent)%\(charging ? ", charging" : "")"
        if let at { s += ", read \(at.formatted(date: .abbreviated, time: .shortened))" }
        return s
    }

    private var symbol: String {
        if charging { return "battery.100percent.bolt" }
        switch battery.percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}
