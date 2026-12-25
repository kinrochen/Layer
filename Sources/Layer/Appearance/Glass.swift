import AppKit
import SwiftUI

/// Native Liquid Glass for floating controls. The older-system material and
/// accessibility fallback keep exactly the same hit targets and layout.
struct GlassSurface: ViewModifier {
    var radius: CGFloat
    var luminance: Double
    var interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    private var opaque: Bool {
        #if DEBUG || LAYER_QA
        if Motion.testSolid { return true }
        #endif
        return solid || contrast == .increased
    }
    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let dark = scheme == .dark
        if opaque {
            content.background(dark ? Color(0x25292F) : Color(0xF6F7F8), in: shape)
                .overlay(shape.strokeBorder(dark ? Color.white.opacity(0.6) : Color.black.opacity(0.56), lineWidth: 1))
        } else if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(interactive), in: shape)
                .background((dark ? Color(0x17202B) : .white).opacity(luminance), in: shape)
                .overlay(shape.strokeBorder(Self.rim, lineWidth: 0.65).allowsHitTesting(false))
                .shadow(color: .black.opacity(0.13), radius: 12, y: 6)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .background((dark ? Color(0x17202B) : .white).opacity(luminance + 0.08), in: shape)
                .overlay(shape.strokeBorder(Self.rim, lineWidth: 0.9).allowsHitTesting(false))
                .shadow(color: .black.opacity(0.16), radius: 14, y: 6)
        }
    }
    static let rim = LinearGradient(
        stops: [
            .init(color: .white.opacity(0.62), location: 0),
            .init(color: .white.opacity(0.12), location: 0.42),
            .init(color: .white.opacity(0.06), location: 0.66),
            .init(color: .white.opacity(0.31), location: 1)
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
}

extension View {
    func frosted(_ radius: CGFloat = 24, tint: Double = 0.32, interactive: Bool = false) -> some View {
        modifier(GlassSurface(radius: radius, luminance: tint, interactive: interactive))
    }
}

/// Keep the compositor's glass at full opacity. Reducing the alpha of the
/// material itself can expose sharp, legible content from windows behind it.
struct WorkspaceGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view: NSView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .clear
            glass.cornerRadius = 0
            glass.contentView = NSView()
            view = glass
        } else {
            let frost = NSVisualEffectView()
            frost.material = .sidebar
            frost.blendingMode = .behindWindow
            frost.state = .active
            view = frost
        }
        view.identifier = NSUserInterfaceItemIdentifier("LayerDesktopFrost")
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

struct DesktopFrost: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
