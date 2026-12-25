import AppKit
import SwiftUI

/// One filter per window. Sheets on the workspace sample the scene inside
/// the window so the wallpaper shows through without exposing another app.
struct FrostedPanel: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduce
    var radius: CGFloat = 26
    var inWorkspace = false
    #if DEBUG || LAYER_QA
    private let inspectionSolid = Motion.testSolid
    #endif
    private var solid: Bool {
        #if DEBUG || LAYER_QA
        if inspectionSolid { return true }
        #endif
        return reduce || contrast == .increased
    }
    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            if solid {
                Ink.shell
            } else {
                if inWorkspace {
                    // A clear lens alone is insufficient over text on the
                    // canvas. Diffuse detail first, then add a legible wash.
                    shape.fill(.ultraThinMaterial)
                    shape.fill(Ink.shell.opacity(dark ? 0.23 : 0.14))
                } else {
                    WindowBackdrop(radius: radius)
                    if #available(macOS 26.0, *) {
                        Color.clear.glassEffect(.clear, in: shape)
                    }
                }
                LinearGradient(
                    stops: [
                        .init(color: Color(0xFBFEFF, 0x9EBCD6).opacity(dark ? 0.22 : 0.40), location: 0),
                        .init(color: Color(0xE5F1FF, 0x243D57).opacity(dark ? 0.14 : 0.26), location: 0.40),
                        .init(color: Color(0xF6FAFF, 0x15243C).opacity(dark ? 0.34 : 0.32), location: 1)
                    ], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .clipShape(shape)
        .overlay {
            if solid {
                shape.strokeBorder(Ink.secondary, lineWidth: 1)
            } else {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            .white.opacity(0.78), .white.opacity(dark ? 0.18 : 0.27), .white.opacity(0.07),
                            .white.opacity(dark ? 0.27 : 0.63)
                        ],
                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.9)
                shape.inset(by: 1).strokeBorder(.white.opacity(dark ? 0.045 : 0.12), lineWidth: 0.8)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct WindowBackdrop: NSViewRepresentable {
    let radius: CGFloat
    func makeNSView(context: Context) -> NSVisualEffectView {
        let material = NSVisualEffectView()
        material.identifier = NSUserInterfaceItemIdentifier("LayerBackdrop")
        material.blendingMode = .behindWindow
        material.state = .active
        material.material = .sidebar
        material.wantsLayer = true
        material.layer?.cornerCurve = .continuous
        material.layer?.cornerRadius = radius
        material.layer?.masksToBounds = true
        return material
    }
    func updateNSView(_ material: NSVisualEffectView, context: Context) {
        material.layer?.cornerRadius = radius
    }
}

struct TrayGrip: View {
    @ObservedObject var model: Workspace
    @State private var hover = false
    var body: some View {
        Capsule().fill(Ink.primary.opacity(hover ? 0.59 : 0.24))
            .frame(width: 38, height: 4)
            .frame(maxWidth: .infinity).frame(height: 18)
            .overlay(TrayMoveZone(model: model, resetOnDoubleClick: true))
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            .accessibilityHidden(true)
    }
}

struct TrayButton: View {
    let name: String
    let symbol: String
    var prominent = false
    var fill = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                Text(name).font(.system(size: 13, weight: .medium)).lineLimit(1).minimumScaleFactor(0.9)
            }
            .padding(.horizontal, 15).frame(maxWidth: fill ? .infinity : nil, minHeight: 37)
            .foregroundStyle(prominent ? Ink.onAccent : Ink.primary)
            .background {
                if prominent {
                    Capsule().fill(Ink.accent)
                        .overlay(Capsule().strokeBorder(.white.opacity(0.20), lineWidth: 0.7))
                } else {
                    Color.clear.frosted(19, tint: 0.08)
                }
            }
            .contentShape(Capsule())
        }.buttonStyle(ButtonInk(style: .icon, radius: 19)).accessibilityLabel(name)
    }
}

/// Reuse the parent blur. Long lists get a translucent fill and a rim,
/// never hundreds of separate material filters.
struct GlassRow: View {
    var selected = false
    var hover = false
    var radius: CGFloat = 15
    var tint = Ink.paper
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduce
    @Environment(\.colorSchemeContrast) private var contrast
    #if DEBUG || LAYER_QA
    private let inspectionSolid = Motion.testSolid
    #endif
    private var solid: Bool {
        #if DEBUG || LAYER_QA
        if inspectionSolid { return true }
        #endif
        return reduce || contrast == .increased
    }
    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let wash = selected ? Ink.selected : tint
        let strength = solid ? 1.0 : (selected ? 0.82 : (hover ? 0.73 : (dark ? 0.46 : 0.51)))
        ZStack {
            shape.fill(wash.opacity(strength))
                .shadow(color: .black.opacity(dark ? 0.13 : 0.055), radius: hover ? 9 : 6, y: hover ? 4 : 2)
            if !solid && !selected {
                shape.fill(
                    LinearGradient(
                        colors: [.white.opacity(dark ? 0.09 : 0.34), .white.opacity(0.005)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            if selected || solid || hover {
                shape.strokeBorder(
                    selected ? Ink.accent : solid ? Ink.secondary : Ink.accent.opacity(0.46),
                    lineWidth: selected ? 2 : 1)
            } else {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            .white.opacity(dark ? 0.29 : 0.90), .white.opacity(dark ? 0.085 : 0.10),
                            .white.opacity(dark ? 0.13 : 0.62)
                        ],
                        startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 0.80)
            }
        }
        .allowsHitTesting(false)
        .animation(Motion.ease(0.12), value: hover)
    }
}
