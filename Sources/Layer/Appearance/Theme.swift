import AppKit
import LayerCore
import SwiftUI

extension NSColor {
    convenience init(layer hex: Int, alpha: Double = 1) {
        self.init(
            srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
    static func pair(_ light: Int, _ dark: Int) -> NSColor {
        NSColor(name: nil) { app in NSColor(layer: app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light) }
    }
}
extension Color {
    init(_ rgb: Int) { self.init(nsColor: NSColor(layer: rgb)) }
    init(_ light: Int, _ dark: Int) { self.init(nsColor: .pair(light, dark)) }
}

enum Ink {
    static let paper = Color(0xFEFEFF, 0x30343C)
    static let primary = Color(0x191D24, 0xF6F7FA)
    static let secondary = Color(0x434B5B, 0xDFE5F0)
    static let accent = Color(0x174EA2, 0xBCD9FF)
    static let onAccent = Color(0xFFFFFF, 0x142754)
    static let success = Color(0x0E5C43, 0xA5F3D5)
    static let warning = Color(0x8C371D, 0xFFD7C3)
    static let canvas = Color(0xEFF2F7, 0x171E2B)
    static let edge = Color(0xC5D6F5, 0x7B91C6)
    static let shell = Color(0xF7F8FB, 0x121820)
    static let lightShellOpacity = 0.80
    static let darkShellOpacity = 0.72
    static let tool = Color(0xFAFBFF, 0x202735)
    static let line = Color(0x182846, 0xCFDCFF).opacity(0.14)
    static let weak = Color(0xEDF1F8, 0x364053)
    static let hover = Color(0x192E5E, 0xBED4FB).opacity(0.09)
    static let selected = Color(0xE7F1FF, 0x344663)
    static let wheat = Color(0xFFF0C8, 0x4B3E29)
    static let wheatText = Color(0x463419, 0xFFF1CD)
}

enum Motion {
    #if DEBUG || LAYER_QA
    static var testReduced = false
    static var testSolid = false
    #endif
    static var reduced: Bool {
        #if DEBUG || LAYER_QA
        if testReduced { return true }
        #endif
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    static func ease(_ seconds: Double = 0.16) -> Animation {
        reduced ? .linear(duration: 0.06) : .timingCurve(0.2, 0.8, 0.2, 1, duration: seconds)
    }
}

struct ShellMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct ShellBackground: View {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    var radius: CGFloat = 22
    private var solid: Bool {
        #if DEBUG || LAYER_QA
        return opaque || contrast == .increased || Motion.testSolid
        #else
        return opaque || contrast == .increased
        #endif
    }
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            if solid {
                Ink.shell
            } else {
                ShellMaterial()
                if #available(macOS 26.0, *) {
                    Color.clear.glassEffect(.regular, in: shape)
                } else {
                    shape.fill(.thinMaterial)
                }
                let dark = scheme == .dark
                let amount = dark ? Ink.darkShellOpacity : Ink.lightShellOpacity
                LinearGradient(
                    colors: [
                        Ink.shell.opacity(min(1, amount + 0.07)), Ink.shell.opacity(amount),
                        Ink.shell.opacity(min(1, amount + 0.035))
                    ], startPoint: .topLeading, endPoint: .bottomTrailing)
                shape.strokeBorder(GlassSurface.rim, lineWidth: 1.45)
            }
        }
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                contrast == .increased ? Ink.secondary : Color.white.opacity(scheme == .dark ? 0.31 : 0.74),
                lineWidth: contrast == .increased ? 1.5 : 0.8)
        )
        .allowsHitTesting(false)
    }
}

/// Reproduces the layered fold in the product mark at arbitrary scale.
struct LayerMark: View {
    var size: CGFloat = 26
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 36, y: size.height / 36)
            func sheet(_ y: CGFloat) -> Path {
                Path { p in
                    p.move(to: CGPoint(x: 2, y: y))
                    p.addLine(to: CGPoint(x: 16, y: y - 6))
                    p.addQuadCurve(to: CGPoint(x: 20, y: y - 6), control: CGPoint(x: 18, y: y - 7))
                    p.addLine(to: CGPoint(x: 34, y: y))
                    p.addLine(to: CGPoint(x: 20, y: y + 6))
                    p.addQuadCurve(to: CGPoint(x: 16, y: y + 6), control: CGPoint(x: 18, y: y + 7))
                    p.closeSubpath()
                }
            }
            var base = sheet(24)
            base.addRect(CGRect(x: 2, y: 12, width: 32, height: 12))
            context.fill(base, with: .color(Color(0x2849AD)))
            context.fill(sheet(18), with: .color(Color(0x90B4FF)))
            context.fill(sheet(12), with: .color(Color(0x5179EA)))
            context.fill(
                Path { p in
                    p.move(to: CGPoint(x: 2, y: 12))
                    p.addLine(to: CGPoint(x: 16, y: 6))
                    p.addQuadCurve(to: CGPoint(x: 20, y: 6), control: CGPoint(x: 18, y: 5))
                    p.addLine(to: CGPoint(x: 22, y: 7))
                    p.addLine(to: CGPoint(x: 6, y: 14))
                    p.closeSubpath()
                }, with: .color(Color(0xFFAC77)))
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct FileBadge: View {
    let kind: Kind
    var size: CGFloat = 38
    var unavailable = false
    private var ink: Color {
        if unavailable { return Ink.warning }
        switch kind {
        case .image: return Color(0x2B6856, 0xA6E5D3)
        case .quote, .note: return Color(0x80601E, 0x785816)
        case .link: return Color(0x3856A3, 0x3856A3)
        case .file: return Color(0x9A482E, 0x924329)
        }
    }
    private var fill: Color {
        if unavailable { return Color(0xFFE6D6, 0x583728) }
        switch kind {
        case .image: return Color(0xDFF3ED, 0x25483E)
        case .note, .quote: return Color(0xFFF0C8, 0xFFF0CD)
        case .link: return Color(0xE9EFFE, 0xDFE9FF)
        case .file: return Color(0xFBE9E1, 0xFFE4D6)
        }
    }
    var body: some View {
        Image(systemName: unavailable ? "exclamationmark.triangle" : kind.symbol)
            .font(.system(size: size * 0.44, weight: .medium)).foregroundStyle(ink)
            .frame(width: size, height: size)
            .background(fill, in: RoundedRectangle(cornerRadius: size * 0.265, style: .continuous))
            .accessibilityHidden(true)
    }
}

extension View {
    func paper(_ selected: Bool = false, fill: Color = Ink.paper, radius: CGFloat = 14) -> some View {
        background { GlassRow(selected: selected, radius: radius, tint: fill) }
    }
    func layerText(_ size: CGFloat = 14, _ weight: Font.Weight = .regular, _ color: Color = Ink.primary) -> some View {
        font(.system(size: size, weight: weight)).foregroundStyle(color)
    }
}

struct ButtonInk: ButtonStyle {
    enum Style { case icon, quiet, regular, accent, destructive, flat }
    var style: Style = .icon
    var radius: CGFloat = 9
    func makeBody(configuration: Configuration) -> some View {
        Content(configuration: configuration, style: style, radius: radius)
    }
    private struct Content: View {
        let configuration: Configuration
        let style: Style
        let radius: CGFloat
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        @Environment(\.colorSchemeContrast) private var contrast
        var foreground: Color {
            switch style {
            case .accent: Ink.onAccent
            case .destructive: Ink.warning
            case .quiet: Ink.accent
            default: Ink.primary
            }
        }
        var background: Color {
            switch style {
            case .accent: Ink.accent
            case .regular: Ink.paper
            case .flat: Ink.weak
            default: .clear
            }
        }
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: radius, style: radius >= 14 ? .circular : .continuous)
            configuration.label
                .foregroundStyle(foreground)
                .background {
                    if style == .regular || style == .flat {
                        GlassRow(radius: radius, tint: background)
                    } else {
                        shape.fill(background)
                        if style == .accent {
                            shape.fill(
                                LinearGradient(
                                    colors: [.white.opacity(0.10), .clear], startPoint: .top, endPoint: .bottom))
                            shape.strokeBorder(.white.opacity(0.18), lineWidth: 0.8)
                        }
                    }
                }
                .overlay(shape.fill(hover && enabled ? Ink.hover : .clear).allowsHitTesting(false))
                .overlay(
                    shape.strokeBorder(
                        focused ? Ink.accent : (contrast == .increased ? Ink.secondary : .clear),
                        lineWidth: focused ? 2 : 0.8)
                )
                .contentShape(shape)
                .opacity(enabled ? (configuration.isPressed ? 0.68 : 1) : 0.42)
                .onHover { hover = $0 }
        }
    }
}

struct ToolButton: View {
    let symbol: String
    let name: String
    var side: CGFloat = 32
    var point: CGFloat = 15
    var active = false
    var action: () -> Void
    init(
        _ symbol: String, _ name: String, side: CGFloat = 32, point: CGFloat = 15, active: Bool = false,
        action: @escaping () -> Void
    ) {
        self.symbol = symbol
        self.name = name
        self.side = side
        self.point = point
        self.active = active
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: point, weight: .medium))
                .foregroundStyle(active ? Ink.accent : Ink.primary)
                .frame(width: side, height: side)
                .background(active ? Ink.selected : .clear, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(ButtonInk()).help(name).accessibilityLabel(name)
    }
}

struct Pill: View {
    let label: String
    var symbol: String?
    var style: ButtonInk.Style = .regular
    var fill = false
    var height: CGFloat = 36
    let action: () -> Void
    init(
        _ title: String, _ icon: String? = nil, style: ButtonInk.Style = .regular, fill: Bool = false, height: CGFloat = 36,
        action: @escaping () -> Void
    ) {
        label = title
        symbol = icon
        self.style = style
        self.fill = fill
        self.height = height
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 13, weight: .medium)) }
                Text(label).font(.system(size: 14, weight: .medium)).lineLimit(1).minimumScaleFactor(0.9)
            }
            .padding(.horizontal, height >= 36 ? 16 : 10).frame(maxWidth: fill ? .infinity : nil, minHeight: height)
        }
        .buttonStyle(ButtonInk(style: style, radius: height / 2))
        .accessibilityLabel(label)
    }
}

struct MenuGlyph<Content: View>: View {
    let symbol: String
    let name: String
    let content: Content
    @State private var hover = false
    init(_ symbol: String = "ellipsis", _ name: String = "更多操作", @ViewBuilder actions: () -> Content) {
        self.symbol = symbol
        self.name = name
        self.content = actions()
    }
    var body: some View {
        Menu {
            content
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: symbol == "ellipsis" ? .semibold : .medium))
                .foregroundStyle(Ink.primary)
                .frame(width: 30, height: 30)
                .background(hover ? Ink.hover : .clear, in: RoundedRectangle(cornerRadius: 8))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).tint(Ink.secondary).fixedSize()
        .frame(width: 30, height: 30)
        .help(name).accessibilityLabel(name).onHover { hover = $0 }
    }
}

struct MarkedSelection: View {
    var body: some View {
        Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
            .foregroundStyle(Ink.onAccent, Ink.accent)
            .font(.system(size: 17, weight: .medium))
            .background(Circle().fill(Ink.paper).padding(-1.5))
            .accessibilityHidden(true)
    }
}

extension Date {
    var relativeLabel: String {
        let cal = Calendar.current
        let elapsed = Int(-timeIntervalSinceNow)
        if elapsed < 60 { return "刚刚" }
        if elapsed < 3600 { return "\(elapsed / 60) 分钟前" }
        if elapsed < 21600 { return "\(elapsed / 3600) 小时前" }
        if cal.isDateInToday(self) { return "今天" }
        if cal.isDateInYesterday(self) { return "昨天" }
        return formatted(.dateTime.locale(Locale(identifier: "zh_CN")).month().day())
    }
    var exact: String { formatted(.dateTime.locale(Locale(identifier: "zh_CN")).year().month().day().hour().minute()) }
}
