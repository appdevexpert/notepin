import AppKit
import SwiftUI

/// Design tokens from docs/design (collection "OP", Light and Dark). Yellow is only for sound:
/// the line playing now, time links and the playhead.
enum OP {
    private static func c(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let v = a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
        })
    }
    static let paper = c(0xFFFFFF, 0x1C1C1B)
    static let side = c(0xF4F4F2, 0x252524)
    static let ink = c(0x1A1A18, 0xF3F3F0)
    static let mid = c(0x63635D, 0xA6A69F)
    static let line = c(0xE4E4E0, 0x383836)
    static let hover = c(0xE6E6E2, 0x363634)
    static let mark = c(0xFFE14D, 0xFFE14D)
    static let markSoft = c(0xFFF5C7, 0x4A4120)
    static let markInk = c(0x1A1A18, 0x1A1A18)
    /// Text on markSoft: dark on pale yellow, yellow on dark olive.
    /// Switch track and knob when off: the dark-mode values stay visible on the dark settings card.
    static let toggleOff = c(0xE6E6E2, 0x4C4C49)
    static let toggleKnob = c(0xFFFFFF, 0xA6A69F)
    static let stampInk = c(0x1A1A18, 0xFFE14D)
    /// The pin's body: near-black, lifted in dark mode so it stays visible on dark grey.
    static let pinBody = c(0x1A1A18, 0x5C5C58)
    static let wave = c(0xC6C6C0, 0x5C5C58)
    static let btn = c(0x1A1A18, 0xF3F3F0)
    static let btnText = c(0xFFFFFF, 0x1A1A18)
    static let field = c(0xFFFFFF, 0x2C2C2A)
    static let fieldLine = c(0xCFCFC9, 0x4C4C49)
    static let warn = c(0xA85300, 0xF0A04B)
    static let bad = c(0xC2261D, 0xFF7A70)
    static let good = c(0x1F7A3D, 0x5CC97E)
    static let led = Color(red: 1, green: 0.882, blue: 0.302)
}

extension Font {
    static func sf(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
}

extension View {
    /// Text style: size, colour, weight and a fixed line height (design uses explicit line heights).
    func t(_ size: CGFloat, _ color: Color = OP.ink, _ weight: Font.Weight = .regular, lh: CGFloat? = nil) -> some View {
        font(.sf(size, weight)).foregroundStyle(color).lineSpacing(lh.map { max(0, $0 - size * 1.2) } ?? 0)
    }
}

// MARK: buttons

/// 32pt button, 14pt side padding, 8pt corners. Primary is filled ink.
struct NPButtonStyle: ButtonStyle {
    var primary = false
    var height: CGFloat = 32
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .font(.sf(13, .medium))
            .foregroundStyle(primary ? OP.btnText : OP.ink)
            .padding(.horizontal, 14)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: 8).fill(primary ? OP.btn : OP.field))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(primary ? OP.btn : OP.fieldLine, lineWidth: 1))
            .opacity(enabled ? (c.isPressed ? 0.75 : 1) : 0.4)
            .contentShape(Rectangle())
    }
}

extension ButtonStyle where Self == NPButtonStyle {
    static var np: NPButtonStyle { NPButtonStyle() }
    static var npPrimary: NPButtonStyle { NPButtonStyle(primary: true) }
}

/// A plain icon that highlights on hover; used in toolbars, footers and the sidebar.
struct IconButton: View {
    let symbol: String
    var size: CGFloat = 15
    var box: CGFloat = 28
    var color: Color = OP.mid
    var selected = false
    var help: String?
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size)).foregroundStyle(selected ? OP.ink : color)
                .frame(width: box, height: box)
                .background(RoundedRectangle(cornerRadius: 6).fill(hover || selected ? OP.hover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help ?? "")
    }
}

/// 28×28 bordered icon button (menu bar panel: sync, pause, stop).
struct BoxIconButton: View {
    let symbol: String
    var help: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(OP.ink)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8).fill(hover ? OP.hover : OP.field))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(OP.fieldLine))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help(help)
    }
}

/// Yellow time link ("12:04"): plays that moment.
struct Stamp: View {
    let seconds: Double
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Text(Self.clock(seconds)).font(.sf(11, .medium)).monospacedDigit().foregroundStyle(hover ? OP.markInk : OP.stampInk)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5).fill(hover ? OP.mark : OP.markSoft))
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help("Play from here")
    }

    static func clock(_ s: Double) -> String {
        let t = max(0, Int(s)); let h = t / 3600, m = t % 3600 / 60, x = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, x) : String(format: "%d:%02d", m, x)
    }
}

/// 16pt checkbox, filled ink when done.
struct Tick: View {
    let done: Bool
    var body: some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(done ? OP.btn : OP.field)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(done ? OP.btn : OP.mid, lineWidth: 1.25))
            .overlay(done ? Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(OP.btnText) : nil)
            .frame(width: 16, height: 16)
    }
}

/// The ink switch used in Settings (design: 36×20 pill).
/// The title of the settings row a control sits in, so switches can name themselves for VoiceOver.
private struct RowTitleKey: EnvironmentKey { static let defaultValue = "" }
extension EnvironmentValues {
    var rowTitle: String { get { self[RowTitleKey.self] } set { self[RowTitleKey.self] = newValue } }
}

struct NPToggleStyle: ToggleStyle {
    @Environment(\.rowTitle) private var rowTitle
    func makeBody(configuration c: Configuration) -> some View {
        Button { c.isOn.toggle() } label: {
            Capsule().fill(c.isOn ? OP.btn : OP.toggleOff)
                .overlay(alignment: c.isOn ? .trailing : .leading) {
                    Circle().fill(c.isOn ? OP.btnText : OP.toggleKnob).padding(2).shadow(color: .black.opacity(0.15), radius: 1, y: 0.5)
                }
                .frame(width: 38, height: 22)
                .animation(.easeOut(duration: 0.15), value: c.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(rowTitle)
        .accessibilityValue(c.isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}

/// The NotePin mark: yellow rounded square with the black pin.
struct Logo: View {
    var size: CGFloat = 38
    var body: some View {
        let z = size
        RoundedRectangle(cornerRadius: z * 0.24).fill(OP.led)
            .overlay(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: z * 0.18).fill(Color(red: 0.102, green: 0.102, blue: 0.094))
                    .frame(width: z * 0.36, height: z * 0.68)
                    .overlay(alignment: .topLeading) {
                        ZStack(alignment: .topLeading) {
                            ForEach([(0.2, 0.16), (0.315, 0.16), (0.43, 0.09)], id: \.0) { y, w in
                                Capsule().fill(OP.led).frame(width: z * w, height: z * 0.05).offset(x: z * 0.1, y: z * y)
                            }
                        }
                    }
                    .offset(x: z * 0.32, y: z * 0.16)
            }
            .frame(width: z, height: z)
    }
}

/// The pin drawn small, with its status light (menu panel, sidebar).
struct PinGlyph: View {
    var width: CGFloat = 18
    var height: CGFloat = 36
    var led: Color? = OP.led
    var body: some View {
        RoundedRectangle(cornerRadius: width / 2).fill(OP.pinBody)
            .overlay(alignment: .top) {
                if let led { Circle().fill(led).frame(width: width * 0.28, height: width * 0.28).padding(.top, width * 0.39) }
            }
            .frame(width: width, height: height)
    }
}

/// Grouped settings box: white field, 10pt corners, hairline rows.
struct Group2<Content: View>: View {
    var label: String?
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let label { Text(label).t(12, OP.mid, .semibold) }
            VStack(spacing: 0) {
                _VariadicView.Tree(Divided()) { content }
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(OP.field))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(OP.line))
        }
    }

    private struct Divided: _VariadicView_MultiViewRoot {
        func body(children: _VariadicView.Children) -> some View {
            let last = children.last?.id
            ForEach(children) { child in
                child
                if child.id != last { Rectangle().fill(OP.line).frame(height: 1).padding(.horizontal, 14) }
            }
        }
    }
}

/// A settings row: optional icon, title, subtitle, trailing control. 14pt sides, 11pt top/bottom.
struct SRow<Trailing: View>: View {
    var icon: String?
    var iconColor: Color = OP.ink
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 12) {
            if let icon { Image(systemName: icon).font(.system(size: 16)).foregroundStyle(iconColor).frame(width: 18) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).t(13, OP.ink, .medium)
                if let subtitle { Text(subtitle).t(12, OP.mid, lh: 17).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            trailing.environment(\.rowTitle, title)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .frame(minHeight: 44)
    }
}

extension SRow where Trailing == EmptyView {
    init(icon: String? = nil, iconColor: Color = OP.ink, title: String, subtitle: String? = nil) {
        self.icon = icon; self.iconColor = iconColor; self.title = title; self.subtitle = subtitle; trailing = EmptyView()
    }
}

/// A message centred in an empty area (empty library, failed transcript…).
struct CenterMessage<Buttons: View>: View {
    let icon: String
    var iconColor: Color = OP.ink
    let title: String
    let message: String
    @ViewBuilder var buttons: Buttons
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 28)).foregroundStyle(iconColor)
            Text(title).t(17, OP.ink, .semibold)
            Text(message).t(13, OP.mid, lh: 20).multilineTextAlignment(.center).frame(width: 300)
            HStack(spacing: 8) { buttons }.padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 40)
    }
}

/// Thin progress bar: 5pt, line track, ink fill.
struct Bar: View {
    var value: Double?
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(OP.line)
                if let value { Capsule().fill(OP.ink).frame(width: max(5, g.size.width * min(1, max(0, value)))) }
                else { Indeterminate() }
            }
        }
        .frame(height: 5)
    }

    private struct Indeterminate: View {
        @State private var x: CGFloat = -0.3
        var body: some View {
            GeometryReader { g in
                Capsule().fill(OP.ink).frame(width: g.size.width * 0.25).offset(x: g.size.width * x)
                    .onAppear { withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { x = 0.8 } }
            }
            .clipShape(Capsule())
        }
    }
}

/// A rounded field with a clear focus ring, used for license keys and API keys.
struct NPField: View {
    let placeholder: String
    @Binding var text: String
    var mono = false
    var state: FieldState = .normal
    var secure = false
    enum FieldState { case normal, bad }
    @FocusState private var focused: Bool
    var body: some View {
        Group {
            if secure { SecureField(placeholder, text: $text) } else { TextField(placeholder, text: $text) }
        }
        .textFieldStyle(.plain)
        .font(mono ? .system(size: 14, design: .monospaced) : .sf(14))
        .focused($focused)
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 10).fill(OP.field))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(state == .bad ? OP.bad : focused ? OP.ink : OP.fieldLine,
                                                                    lineWidth: state == .bad || focused ? 1.5 : 1))
    }
}
