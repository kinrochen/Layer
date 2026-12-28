import AppKit
import LayerCore
import SwiftUI

/// A single inset selection shared by the preferences bar and the inline
/// controls. Keep all three choices reachable without a pop-up menu.
struct SettingsSegments<Value: Hashable>: View {
    let label: String
    @Binding var value: Value
    let options: [(Value, String, String?)]
    var bar = false
    var stretch = false
    @Namespace private var selection
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduce

    private var solid: Bool {
        #if DEBUG || LAYER_QA
        if Motion.testSolid { return true }
        #endif
        return reduce || contrast == .increased
    }
    var body: some View {
        HStack(spacing: 1) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let chosen = option.0 == value
                Button {
                    withAnimation(Motion.ease(0.18)) { value = option.0 }
                } label: {
                    HStack(spacing: 5) {
                        if let icon = option.2 {
                            Image(systemName: icon).font(.system(size: 13, weight: .medium))
                        }
                        Text(option.1).font(.system(size: bar ? 13 : 12.5, weight: chosen ? .semibold : .medium))
                            .lineLimit(1).minimumScaleFactor(0.92)
                    }
                    .foregroundStyle(chosen && solid ? Ink.onAccent : chosen ? Ink.primary : Ink.secondary)
                    .padding(.horizontal, bar ? 8 : 12)
                    .frame(maxWidth: stretch ? .infinity : nil)
                    .frame(height: bar ? 32 : 26)
                    .background {
                        if chosen {
                            Capsule().fill(solid ? Ink.accent : Color(0xFFFFFF, 0x535E6D).opacity(0.94))
                                .overlay(Capsule().strokeBorder(GlassSurface.rim, lineWidth: 0.8))
                                .shadow(color: .black.opacity(0.13), radius: 2.5, y: 1)
                                .matchedGeometryEffect(id: "selection", in: selection)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(ButtonInk(radius: bar ? 16 : 13))
                .accessibilityLabel(option.1)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(3)
        .background {
            Capsule().fill(solid ? Ink.weak : Ink.primary.opacity(scheme == .dark ? 0.075 : 0.064))
                .overlay(
                    Capsule().strokeBorder(
                        solid ? AnyShapeStyle(Ink.secondary) : AnyShapeStyle(GlassSurface.rim), lineWidth: 0.7))
        }
        .accessibilityElement(children: .contain).accessibilityLabel(label)
    }
}

/// Right-align switches independently of the length of the localized label.
struct SettingSwitch: View {
    let label: String
    @Binding var isOn: Bool
    init(_ label: String, isOn: Binding<Bool>) {
        self.label = label
        _isOn = isOn
    }
    var body: some View {
        HStack(spacing: 14) {
            Text(label).layerText(14, .medium).accessibilityHidden(true)
            Spacer(minLength: 4)
            Toggle(label, isOn: $isOn).labelsHidden().toggleStyle(.switch)
        }
    }
}

/// NSWindow is movable by its background. Keep drags on the miniature display
/// local to the editor even when the pointer leaves its bounds.
final class EdgeMapInput: NSView {
    var move: ((CGPoint, CGRect) -> Void)?
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) { move?(convert(event.locationInWindow, from: nil), bounds) }
    override func mouseDragged(with event: NSEvent) { move?(convert(event.locationInWindow, from: nil), bounds) }
}

private struct EdgeMapGesture: NSViewRepresentable {
    var change: (CGPoint, CGRect) -> Void
    func makeNSView(context: Context) -> EdgeMapInput { EdgeMapInput() }
    func updateNSView(_ view: EdgeMapInput, context: Context) { view.move = change }
}

/// These tiles never need the full-size backdrop. Share one small decode per resource.
private enum SettingsArtwork {
    static let ridge = load("Ridge")
    static let desktop = load("Tide")

    private static func load(_ name: String) -> Task<CGImage?, Never> {
        Task.detached(priority: .utility) {
            Bundle.main.url(forResource: name, withExtension: "png").flatMap { Media.thumbnail($0, maxPixels: 360) }
        }
    }
}

/// The map and the conventional keyboard-accessible controls share one binding.
struct EdgePositionEditor: View {
    @Binding var preferences: Preferences
    @State private var ridge: CGImage?
    private static let margin: Double = 19
    private var side: EdgeSide { preferences.side }
    private var sideName: String {
        switch side {
        case .left: "左侧"
        case .right: "右侧"
        case .top: "顶部"
        case .bottom: "底部"
        }
    }
    private var positionLabel: String {
        let value = Int((preferences.position * 100).rounded())
        if value == 50 { return "居中" }
        return (side.isHorizontal ? "从左 " : "从上 ") + "\(value)%"
    }
    var body: some View {
        HStack(spacing: 21) {
            map.frame(width: 164, height: 102)
                .task { ridge = await SettingsArtwork.ridge.value }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("把手位置").layerText(14, .semibold)
                    Text(sideName + " · " + positionLabel).layerText(12, .regular, Ink.secondary).monospacedDigit()
                    Spacer(minLength: 4)
                    if preferences.position != 0.5 {
                        Button("移回中点") { withAnimation(Motion.ease(0.15)) { preferences.position = 0.5 } }
                            .buttonStyle(.link).font(.system(size: 12))
                            .accessibilityLabel("把手移到边缘中点")
                    }
                }
                SettingsSegments(
                    label: "屏幕边缘", value: $preferences.side,
                    options: [
                        (.left, "左侧", "sidebar.left"), (.right, "右侧", "sidebar.right"),
                        (.top, "顶部", "rectangle.topthird.inset.filled"),
                        (.bottom, "底部", "rectangle.bottomthird.inset.filled")
                    ], stretch: true)
                HStack(spacing: 8) {
                    Text(side.isHorizontal ? "左" : "上").layerText(12, .medium, Ink.secondary)
                    Slider(value: $preferences.position, in: 0...1)
                        .accessibilityLabel("把手位置").accessibilityValue(sideName + "，" + positionLabel)
                    Text(side.isHorizontal ? "右" : "下").layerText(12, .medium, Ink.secondary)
                }
            }
        }
    }
    private var map: some View {
        GeometryReader { geometry in
            let bounds = CGRect(origin: .zero, size: geometry.size)
            let track = bounds.insetBy(dx: 5, dy: 5)
            let point = preferences.placement.point(in: track, inset: Self.margin)
            let screen = RoundedRectangle(cornerRadius: 12, style: .continuous)
            ZStack {
                Group {
                    if let ridge {
                        Image(decorative: ridge, scale: 1).resizable().interpolation(.high).scaledToFill()
                    } else {
                        LinearGradient(colors: [Color(0x95B3DB), Color(0x344C68)], startPoint: .top, endPoint: .bottom)
                    }
                }
                .frame(width: track.width, height: track.height).clipShape(screen)
                .overlay(screen.strokeBorder(.white.opacity(0.45), lineWidth: 0.8))
                .shadow(color: .black.opacity(0.16), radius: 3, y: 1.5)
                .position(x: bounds.midX, y: bounds.midY)
                Capsule()
                    .fill(.white)
                    .frame(width: side.isHorizontal ? 32 : 9, height: side.isHorizontal ? 9 : 32)
                    .overlay(
                        Capsule().fill(Color(0x3975E7))
                            .frame(width: side.isHorizontal ? 22 : 3, height: side.isHorizontal ? 3 : 22)
                    )
                    .shadow(color: .black.opacity(0.32), radius: 2.8, y: 0.8)
                    .position(point)
            }
            .frame(width: bounds.width, height: bounds.height)
            .overlay {
                EdgeMapGesture { location, rect in
                    let target = preferences.placement.moving(
                        to: location, in: rect.insetBy(dx: 5, dy: 5), inset: Self.margin)
                    let fraction = abs(target.position - 0.5) < 0.025 ? 0.5 : (target.position * 100).rounded() / 100
                    preferences.placement = EdgePlacement(side: target.side, position: fraction)
                }
            }
        }
        .help("点按或拖动到屏幕四边，调整把手的位置")
        .accessibilityHidden(true)
    }
}

struct BackdropChoices: View {
    @ObservedObject var model: Workspace
    @Environment(\.accessibilityReduceTransparency) private var reduce
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var receiving = false
    private var choice: StudioBackdrop { model.preferences.backdrop ?? .ridge }
    @State private var ridge: NSImage?
    @State private var desktop: NSImage?
    private var solid: Bool {
        #if DEBUG || LAYER_QA
        if Motion.testSolid { return true }
        #endif
        return reduce || contrast == .increased
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("空间背景").layerText(14, .medium)
                Spacer()
                HStack(spacing: 10) {
                    tile(.ridge)
                    tile(.desktop)
                    tile(.custom)
                        .dropDestination(for: URL.self) { urls, _ in
                            guard !model.wallpaperBusy, urls.count == 1, let url = urls.first, url.isFileURL else {
                                return false
                            }
                            model.importWallpaper(url)
                            return true
                        } isTargeted: {
                            receiving = $0
                        }
                }
            }
            if choice == .desktop {
                if solid {
                    Text("系统已开启减少透明度或增强对比度，空间会使用纯色背景。")
                        .layerText(12, .regular, Ink.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: 10) {
                        Text("玻璃模糊强度").layerText(14, .medium).accessibilityHidden(true)
                        Spacer()
                        Text("弱").layerText(12, .medium, Ink.secondary).accessibilityHidden(true)
                        Slider(value: $model.preferences.glassBlur, in: 0...1)
                            .frame(width: 303).accessibilityLabel("玻璃模糊强度")
                            .accessibilityValue(model.preferences.glassBlur.formatted(.percent))
                            .help("向左减弱模糊，向右增强模糊。只影响桌面和后方窗口。")
                        Text("强").layerText(12, .medium, Ink.secondary).accessibilityHidden(true)
                    }
                }
            } else if choice == .custom && model.wallpaperPreview != nil {
                HStack(spacing: 10) {
                    Text("背景副本仅保存在这台 Mac 上。").layerText(12, .regular, Ink.secondary)
                    Spacer()
                    Pill("更换图片…", "photo", height: 28) { model.chooseWallpaperFile() }
                    Pill("移除", "minus.circle", height: 28) { model.removeWallpaper() }
                        .help("移除 Layer 的背景副本，保留原图")
                }.disabled(model.wallpaperBusy)
            }
            if let problem = model.wallpaperProblem {
                Label(problem, systemImage: "exclamationmark.circle")
                    .layerText(12, .medium, Ink.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.accessibilityElement(children: .contain).accessibilityLabel("空间背景")
        .task {
            let mountain = SettingsArtwork.ridge, tide = SettingsArtwork.desktop
            ridge = await mountain.value.map { NSImage(cgImage: $0, size: .zero) }
            desktop = await tide.value.map { NSImage(cgImage: $0, size: .zero) }
        }
    }
    private func tile(_ item: StudioBackdrop) -> some View {
        let selected = item == choice
        let custom = item == .custom
        let active = custom && receiving
        let frame = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return Button {
            if custom && selected { model.chooseWallpaperFile() } else { model.chooseBackdrop(item) }
        } label: {
            ZStack(alignment: .bottomLeading) {
                sample(item)
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.22),
                        .init(color: .black.opacity(0.56), location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                HStack(spacing: 4) {
                    Text(item.rawValue).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 0)
                    if custom && model.wallpaperBusy {
                        ProgressView().controlSize(.mini).environment(\.colorScheme, .dark)
                    } else if selected {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 12))
                    }
                }.foregroundStyle(.white).shadow(color: .black.opacity(0.25), radius: 1, y: 1)
                    .padding(.horizontal, 9).padding(.bottom, 7)
                if active {
                    Ink.accent.opacity(0.8).overlay(
                        Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(.white))
                }
            }
            .frame(width: 105, height: 59).clipShape(frame)
            .overlay(frame.strokeBorder(GlassSurface.rim, lineWidth: 0.8))
            .padding(2)
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(selected || active ? Ink.accent : .clear, lineWidth: 2)
            )
            .contentShape(frame)
        }.buttonStyle(.plain).disabled(custom && model.wallpaperBusy)
            .help(custom ? "点按选取图片，或将一张图片拖到这里" : item == .desktop ? "实时透出桌面和后方窗口" : "使用内置山景")
            .accessibilityLabel(item.rawValue)
            .accessibilityHint(custom ? "选取本机图片作为背景" : "")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func photo(_ scene: NSImage) -> some View {
        Image(nsImage: scene).resizable().interpolation(.high).scaledToFill()
            .frame(width: 105, height: 59).clipped()
    }
    @ViewBuilder private func sample(_ item: StudioBackdrop) -> some View {
        switch item {
        case .ridge:
            if let ridge { photo(ridge) } else { Color(0x304660) }
        case .desktop:
            // Tiny window over an illustrated desktop. Never read the user's screen.
            ZStack {
                if let scene = desktop {
                    photo(scene).scaleEffect(1.6)
                } else {
                    Color(0x597793)
                }
                let window = RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                window.fill(.white.opacity(solid ? 0.75 : 0.29))
                    .overlay(window.strokeBorder(.white.opacity(0.82), lineWidth: 0.85))
                    .overlay(alignment: .topLeading) {
                        HStack(spacing: 2) {
                            ForEach(0..<3, id: \.self) { _ in Circle().fill(.white).frame(width: 2.8, height: 2.8) }
                        }.padding(4)
                    }
                    .shadow(color: .black.opacity(0.23), radius: 3, y: 1)
                    .frame(width: 47, height: 27).offset(y: -8)
            }
            .blur(radius: solid ? 0 : 0.5 + 5.5 * model.preferences.glassBlur)
        case .custom:
            if let scene = model.wallpaperPreview {
                photo(scene)
            } else {
                LinearGradient(
                    colors: [Color(0x8BACBC), Color(0x526B86)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                .overlay {
                    Image(systemName: "photo.badge.plus").font(.system(size: 21, weight: .medium))
                        .symbolRenderingMode(.hierarchical).foregroundStyle(.white).offset(y: -8)
                }
            }
        }
    }
}
