import AppKit
import LayerCore
import SwiftUI

enum StudioBackdrop: String, Codable, CaseIterable, Identifiable {
    case ridge = "雾岭"
    case desktop = "透过桌面"
    case custom = "自定义"
    // A retired or unknown background must not invalidate all preferences.
    init(from decoder: Decoder) throws {
        let name = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: name) ?? .ridge
    }
    var id: String { rawValue }
}
extension View {
    // Keep loose white labels legible even on a user's white photograph,
    // without darkening the rest of the workspace.
    func overWallpaper() -> some View {
        self.shadow(color: .black.opacity(0.72), radius: 1.5, y: 0.8)
            .shadow(color: .black.opacity(0.42), radius: 5, y: 1)
    }
}

enum StudioMetrics {
    static func header(_ height: CGFloat) -> CGFloat { height < 560 ? 60 : height < 730 ? 72 : 86 }
    static func footer(_ height: CGFloat) -> CGFloat { height < 560 ? 66 : height < 730 ? 74 : 84 }
}

enum Depth: Int, CaseIterable, Identifiable {
    case desk, folders, months, years
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .desk: "工作台"
        case .folders: "工作夹"
        case .months: "月份"
        case .years: "年份"
        }
    }
    var symbol: String {
        switch self {
        case .desk: "rectangle.3.group"
        case .folders: "folder"
        case .months: "calendar"
        case .years: "square.grid.3x3"
        }
    }
}

struct StudioAtmosphere: View {
    @ObservedObject var model: Workspace
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    static let landscape: NSImage? = Bundle.main.url(forResource: "Ridge", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }
    private var mode: StudioBackdrop { model.preferences.backdrop ?? .ridge }
    private var opaque: Bool {
        #if DEBUG || LAYER_QA
        if Motion.testSolid { return true }
        #endif
        return solid || contrast == .increased
    }
    var body: some View {
        GeometryReader { geo in
            if mode == .desktop {
                if opaque {
                    Color(0x18242F)
                } else {
                    // Leave the middle of the actual window clear. Only the
                    // white chrome at the two ends needs a contrast scrim.
                    WorkspaceGlass()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .overlay { desktopOverlay(geo.size) }
                }
            } else {
                artwork(geo.size)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
    func desktopOverlay(_ size: CGSize) -> some View {
        Color.black.opacity(model.preferences.glassShade)
            .frame(width: size.width, height: size.height)
            .overlay { chromeShade(size.height) }
    }
    private func chromeShade(_ height: CGFloat) -> some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [.black.opacity(0.64), .black.opacity(0.43), .clear],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: min(height * 0.28, StudioMetrics.header(height) + model.stageInsets.top + 58))
            Spacer(minLength: 0)
            LinearGradient(
                colors: [.clear, .black.opacity(0.42), .black.opacity(0.65)],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: min(height * 0.28, StudioMetrics.footer(height) + model.stageInsets.bottom + 54))
        }
    }
    private func artwork(_ size: CGSize) -> some View {
        let distance = Double(model.depth.rawValue)
        let custom = mode == .custom
        let scene = custom ? model.wallpaperImage ?? model.wallpaperPreview : Self.landscape
        return ZStack {
            Color(0x18242F)
            if let scene {
                Image(nsImage: scene).resizable().interpolation(.high).scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(custom || opaque || Motion.reduced ? 1 : 1.10 - distance * 0.03)
                    .animation(custom || opaque ? nil : Motion.ease(0.55), value: distance)
            }
            if custom {
                chromeShade(size.height)
                if contrast == .increased { Color.black.opacity(0.26) }
            } else {
                LinearGradient(
                    stops: [
                        .init(color: Color(0x061933).opacity(scheme == .light ? 0.51 : 0.66), location: 0),
                        .init(color: Color(0x0B172B).opacity(scheme == .light ? 0.18 : 0.36), location: 0.38),
                        .init(color: Color(0x07111A).opacity(scheme == .light ? 0.32 : 0.51), location: 0.74),
                        .init(color: Color(0x06101A).opacity(0.74), location: 1)
                    ], startPoint: .top, endPoint: .bottom)
            }
            Color.black.opacity(distance * 0.06)
        }.frame(width: size.width, height: size.height).clipped()
    }
}

/// A separated control and label allow the background glass to be interactive
/// without recompositing the artwork while the canvas is moving.
struct StudioControl: View {
    let symbol: String
    let title: String
    var side: CGFloat
    var size: CGFloat
    let action: () -> Void
    @State private var hover = false
    init(_ symbol: String, _ title: String, side: CGFloat = 38, size: CGFloat = 16, action: @escaping () -> Void) {
        self.symbol = symbol
        self.title = title
        self.side = side
        self.size = size
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .medium))
                .frame(width: side, height: side).contentShape(Circle())
                .background(.white.opacity(hover ? 0.14 : 0), in: Circle())
        }.buttonStyle(.plain).foregroundStyle(.white).help(title).accessibilityLabel(title)
            .onHover { hover = $0 }
    }
}

struct StudioAction: View {
    var title: String
    var symbol: String
    var primary: Bool
    var action: () -> Void
    @State private var hover = false
    init(_ title: String, _ symbol: String, primary: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.primary = primary
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                Text(title).font(.system(size: 14, weight: .medium))
            }.lineLimit(1).fixedSize().padding(.horizontal, 16).frame(height: 38)
                .foregroundStyle(primary ? Color(0x182635) : Color.white)
                .background(.white.opacity(primary ? hover ? 1 : 0.93 : hover ? 0.17 : 0.07), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(primary ? 0.44 : 0.13), lineWidth: 0.7))
                .contentShape(Capsule())
        }.buttonStyle(.plain).onHover { hover = $0 }
    }
}

struct DepthSelector: View {
    @ObservedObject var model: Workspace
    @Namespace private var selection
    @State private var hovering: Depth?
    var compact: Bool
    var body: some View {
        HStack(spacing: 1) {
            ForEach(Depth.allCases) { value in
                let chosen = model.depth == value
                Button {
                    model.go(to: value)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: value.symbol).font(.system(size: 14, weight: chosen ? .semibold : .regular))
                        if !compact { Text(value.title).font(.system(size: 13, weight: chosen ? .semibold : .medium)) }
                    }
                    .frame(width: compact ? 40 : value == .folders || value == .desk ? 87 : 74, height: 34)
                    .foregroundStyle(chosen ? Color(0x162636) : Color.white)
                    .background {
                        if chosen {
                            Capsule().fill(.white.opacity(0.94)).matchedGeometryEffect(id: "selector", in: selection)
                                .shadow(color: .black.opacity(0.16), radius: 3, y: 1)
                        } else if hovering == value {
                            Capsule().fill(.white.opacity(0.12))
                        }
                    }.contentShape(Capsule())
                }.buttonStyle(.plain).help("\(value.title)  ⌘\(value.rawValue+1)").accessibilityLabel(value.title)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                    .onHover { hovering = $0 ? value : nil }
            }
        }.padding(4).frosted(22, tint: 0.42)
            .animation(Motion.ease(0.28), value: model.depth)
    }
}

struct StudioHeading: View {
    @ObservedObject var model: Workspace
    @ObservedObject var motion: StudioMotion
    let width: CGFloat
    private var compact: Bool { width < 1020 }
    private var labelWidth: CGFloat {
        let back: CGFloat =
            (model.depth == .desk ? 0 : 48) + (model.returnToSearch != nil || model.readingAnchor != nil ? 48 : 0)
        return min(550, max(70, width * 0.5 - (compact ? 145 : 233) - back))
    }
    /// AppKit menus tend to report an unconstrained title as their minimum
    /// width. Shorten the displayed title only. VoiceOver and help keep it all.
    private var shortTitle: String {
        let name = model.depth == .desk ? model.current.name : model.depth == .folders ? "工作夹" : "时间线"
        let font = NSFont.systemFont(ofSize: compact ? 19 : 23, weight: .semibold)
        let available = labelWidth - (width > 810 && model.depth == .desk ? 61 : 33)
        func fits(_ string: String) -> Bool {
            (string as NSString).size(withAttributes: [.font: font]).width < available
        }
        if fits(name) { return name }
        let letters = Array(name.prefix(160))
        var low = 1, high = letters.count
        func display(_ n: Int) -> String {
            let tail = n / 3
            return String(letters.prefix(n - tail)) + "…" + String(name.suffix(tail))
        }
        while low < high {
            let mid = (low + high + 1) / 2
            if fits(display(mid)) { low = mid } else { high = mid - 1 }
        }
        return display(low)
    }
    var body: some View {
        ZStack {
            HStack(spacing: 10) {
                if model.returnToSearch != nil {
                    StudioControl("arrow.uturn.backward", "返回搜索结果") { model.resumeSearch() }.frosted(19)
                } else if model.readingAnchor != nil {
                    StudioControl("arrow.uturn.backward", "返回相关资料") { model.returnToReading() }.frosted(19)
                }
                if model.depth != .desk {
                    StudioControl(
                        "chevron.backward",
                        motion.review != nil ? "返回月份  Esc" : motion.trail.isEmpty ? "回到\(model.current.name)" : "返回上一层"
                    ) { model.back() }
                    .frosted(19)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Menu {
                        if model.depth != .desk {
                            Button("返回「\(model.current.name)」") { model.go(to: .desk) }
                            Divider()
                        }
                        Button("暂存区") { model.enterStudio(Folder.inboxID) }
                        ForEach(model.orderedFolders.prefix(9)) { folder in
                            Button(folder.name) { model.enterStudio(folder.id) }
                        }
                        Divider()
                        if model.current.isInbox && !model.items.isEmpty && model.depth == .desk {
                            Button("整理暂存区…") { model.showOrganizer() }
                        }
                        Button("全部工作夹") { model.go(to: .folders) }
                        Button("新建工作夹…") { model.folderForm(.new) }
                        if !model.current.isInbox {
                            if !model.current.archived {
                                Button(model.history.pinned.contains(model.currentID) ? "取消置顶" : "置顶工作夹") {
                                    model.history.togglePin(model.current)
                                }
                            }
                            Button("更改名称…") { model.folderForm(.rename) }
                            Button(model.current.archived ? "取消归档" : "归档当前工作夹") {
                                model.archive(model.currentID, !model.current.archived)
                            }
                        }
                        Button("管理工作夹…") { model.push(.folders) }
                        Button("已归档…") { model.push(.archive) }
                    } label: {
                        HStack(spacing: 8) {
                            if width > 810 && model.depth == .desk {
                                Image(systemName: model.current.isInbox ? "tray" : "folder")
                                    .font(.system(size: 19, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                            }
                            Text(shortTitle)
                                .font(.system(size: compact ? 19 : 23, weight: .semibold))
                                .lineLimit(1).truncationMode(.middle)
                            Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).opacity(0.8)
                        }.frame(maxWidth: labelWidth, alignment: .leading)
                            .foregroundStyle(.white).overWallpaper()
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).tint(.white)
                    .frame(maxWidth: labelWidth, alignment: .leading).clipped()
                    .help(model.current.name).accessibilityLabel("切换工作夹，当前是" + model.current.name)
                    if model.depth == .desk, let folder = model.resumeFolder {
                        ResumeProject(model: model, folder: folder, board: true)
                            .padding(.horizontal, 10).frame(height: 28)
                            .frosted(14, tint: 0.10, interactive: true)
                            .environment(\.colorScheme, .dark)
                            .frame(maxWidth: labelWidth, alignment: .leading)
                    } else if width > 880 && model.depth == .desk, let recent = model.currentNotes.first {
                        Button {
                            model.push(.timeline)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "clock.arrow.circlepath").font(.system(size: 12))
                                Text(recent.body).lineLimit(1)
                            }.font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.86))
                                .shadow(color: .black.opacity(0.32), radius: 4, y: 2)
                        }.buttonStyle(.plain).help(recent.body)
                            .frame(maxWidth: labelWidth, alignment: .leading)
                    }
                }
                Spacer()
                HStack(spacing: 0) {
                    StudioControl("magnifyingglass", "搜索  ⌘F", size: 17) { model.beginSearch() }
                    if width > 780 { StudioControl("sidebar.right", "切到托盘  ⌘B", size: 17) { model.toTray() } }
                    MenuGlyph("ellipsis", "更多") { StudioCommands(model: model) }
                        .frame(width: 38, height: 38)
                }.padding(.horizontal, 4).padding(.vertical, 2).frosted(22, tint: 0.38)
                StudioControl("xmark", "收起空间  Esc", side: 42, size: 15) { model.collapse() }
                    .frosted(21, tint: 0.37, interactive: true)
            }.padding(.horizontal, width <= 790 ? 17 : 30)
            DepthSelector(model: model, compact: compact)
        }
    }
}

struct StudioCommands: View {
    @ObservedObject var model: Workspace
    var body: some View {
        Button("切到托盘") { model.toTray() }
        Button("管理工作夹…") { model.push(.folders) }
        Button("新建工作夹…") { model.folderForm(.new) }
        if model.depth == .desk {
            Button("存为工作夹…") { model.folderForm(.save) }.disabled(model.items.isEmpty)
            Button("续记…") { model.push(.timeline) }
            if !model.selection.isEmpty {
                Menu("所选资料") { CardCommands(model: model, cards: model.selected) }
            }
            Button("导出全部…") { model.export(model.items) }.disabled(model.items.isEmpty)
        }
        Divider()
        Menu("外观") { StudioOptions(model: model) }
        if model.report != nil { Button("投放详情…") { model.push(.report) } }
        Button("最近删除…") { model.push(.trash) }
        Button("使用帮助…") { model.push(.guide) }
        Button("设置…") { model.host?.showSettings() }
    }
}

struct StudioOptions: View {
    @ObservedObject var model: Workspace
    var body: some View {
        Picker(
            "空间背景",
            selection: Binding(
                get: { model.preferences.backdrop ?? .ridge },
                set: { model.chooseBackdrop($0) })
        ) {
            ForEach(StudioBackdrop.allCases) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.inline)
        if model.wallpaperPreview != nil {
            Button("更换背景图片…") { model.chooseWallpaperFile() }.disabled(model.wallpaperBusy)
            Button("移除自定义图片") { model.removeWallpaper() }.disabled(model.wallpaperBusy)
        }
        Divider()
        Toggle(
            "显示定位点", isOn: Binding(get: { model.preferences.showDots ?? false }, set: { model.preferences.showDots = $0 }))
    }
}
