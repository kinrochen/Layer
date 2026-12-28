import AppKit
import LayerCore
import SwiftUI

struct Board: View {
    @ObservedObject var model: Workspace
    private var active: Bool { model.page == nil || model.page == .gallery }
    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            VStack(spacing: 0) {
                StudioHeading(model: model, motion: model.studioMotion, width: size.width).frame(
                    height: StudioMetrics.header(size.height)
                ).environment(
                    \.colorScheme, .dark)
                ZStack {
                    StudioInterior(model: model, motion: model.studioMotion)
                    if model.recognition != nil, active {
                        VStack {
                            RecognitionBar(model: model).frame(maxWidth: 380).padding(.top, 6)
                            Spacer(minLength: 0)
                        }.frame(maxWidth: .infinity)
                    } else if let notice = model.notice, active {
                        VStack {
                            NoticeBar(model: model, notice: notice).frame(maxWidth: 450).padding(.top, 6)
                            Spacer(minLength: 0)
                        }.frame(maxWidth: .infinity)
                    } else if model.importing > 0 {
                        VStack {
                            SavingBar(model: model).frame(maxWidth: 420).padding(.top, 6)
                            Spacer(minLength: 0)
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                StudioFooter(model: model, motion: model.studioMotion, width: size.width).frame(
                    height: StudioMetrics.footer(size.height)
                ).environment(
                    \.colorScheme, .dark)
            }
            .frame(width: size.width, height: size.height)
            .foregroundStyle(.white)
            .tint(.white)
        }
        .padding(model.stageInsets)
        .allowsHitTesting(active)
        .accessibilityHidden(!active)
    }
}

private struct StudioInterior: View {
    @ObservedObject var model: Workspace
    @ObservedObject var motion: StudioMotion
    var body: some View {
        let depth = model.depth
        ZStack {
            ZStack {
                CanvasBridge(model: model)
                if model.boardEmpty { StudioWelcome(model: model) }
            }
            .allowsHitTesting(model.page == nil)
            .accessibilityHidden(model.page != nil)
            .scaleEffect(depth == .desk || Motion.reduced ? 1 : 0.135)
            .offset(
                x: depth == .desk || Motion.reduced ? 0 : (motion.enteredFrom.x - 0.5) * model.boardSize.width,
                y: depth == .desk || Motion.reduced ? 0 : (motion.enteredFrom.y - 0.5) * model.boardSize.height
            )
            .opacity(depth == .desk ? 1 : 0)
            if depth != .desk {
                StudioAtlas(model: model).id(model.atlasGeneration).environment(\.colorScheme, .dark)
                    .transition(Motion.reduced ? .opacity : .scale(scale: 1.23).combined(with: .opacity))
                    .allowsHitTesting(model.page == .gallery)
                    .accessibilityHidden(model.page != .gallery)
            }
        }
        .coordinateSpace(name: "StudioInterior")
        .scaleEffect(Motion.reduced ? 1 : max(0.8, 1 + motion.lean * 0.78))
        .animation(Motion.ease(0.37), value: depth)
    }
}

private struct StudioFooter: View {
    @ObservedObject var model: Workspace
    @ObservedObject var motion: StudioMotion
    let width: CGFloat
    private var broad: Bool { width >= 990 }
    var body: some View {
        ZStack {
            HStack(spacing: 12) {
                if model.depth == .desk {
                    if broad {
                        VStack(alignment: .leading, spacing: 5) {
                            let count = model.selection.isEmpty ? model.boardCount : "选中 \(model.selection.count) 项"
                            Text(count).font(.system(size: 13, weight: .semibold))
                            if !model.boardEmpty {
                                let hint = model.selection.count == 1 && model.selectionInStack
                                    ? "仅此项 · 所在叠共 \(model.selection.first.map { model.stacks.members($0).count } ?? 0) 项"
                                    : (!model.preferences.taught && model.camera.zoom <= 0.48 ? "选中后按 ⌘C 复制" : "空格快速查看")
                                Text(hint).font(.system(size: 12)).foregroundStyle(.white.opacity(0.72))
                            } else {
                                Text(
                                    model.preferences.shortcut.enabled && !model.keyConflict
                                        ? "\(model.preferences.shortcut.label) 呼出" : "从菜单栏呼出"
                                )
                                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.72))
                            }
                        }.frame(width: 150, alignment: .leading).overWallpaper()
                    }
                    Spacer(minLength: 0)
                    if !model.boardEmpty {
                        ZoomTools(model: model, readout: model.zoomReadout, compact: width < 810)
                    } else if model.introduction {
                        Button("跳过引导") {
                            model.finishLesson()
                        }
                        .buttonStyle(.plain).font(.system(size: 13))
                    }
                } else if motion.review != nil {
                    if width >= 990 {
                        Text("空格快速查看   ·   回车定位").font(.system(size: 13)).foregroundStyle(.white.opacity(0.9))
                            .overWallpaper()
                        Spacer()
                        Text("Esc 返回月份").font(.system(size: 13)).foregroundStyle(.white.opacity(0.9)).overWallpaper()
                    }
                } else {
                    if width >= 850 {
                        Label("捏合缩放  ·  点按进入", systemImage: "hand.pinch")
                            .font(.system(size: 13)).foregroundStyle(.white.opacity(0.9)).overWallpaper()
                    }
                    Spacer()
                    HStack(spacing: 2) {
                        StudioControl("minus", "缩远一层  ⌘−", side: 34, size: 13) { model.farther() }.disabled(
                            model.depth == .years)
                        Text(model.depth.title).font(.system(size: 13, weight: .medium)).padding(.horizontal, 6)
                        StudioControl("plus", "靠近一层  ⌘+", side: 34, size: 13) { model.closer() }
                    }.padding(4).frosted(23)
                }
            }
            if model.depth == .desk {
                if !model.boardEmpty {
                    dock
                        .offset(x: broad ? 0 : width > 780 ? -60 : -78)
                } else if !model.current.isInbox {
                    StudioAction("写续记", "square.and.pencil") { model.startEdit(.addEntry) }
                }
            } else if motion.review != nil {
                HStack(spacing: 4) {
                    StudioAction("快速查看", "eye") { model.activateReview(preview: true) }
                    StudioAction("定位到工作夹", "folder", primary: true) { model.activateReview(preview: false) }
                }.padding(5).frosted(25, tint: 0.43)
            } else {
                HStack(spacing: 5) {
                    StudioAction("新建工作夹", "folder.badge.plus") { model.folderForm(.new) }
                    if width > 790 {
                        StudioAction("管理", "slider.horizontal.3") { model.push(.folders) }
                    }
                }.padding(5).frosted(25, tint: 0.43)
            }
        }
        .frame(maxWidth: .infinity).padding(.horizontal, width < 810 ? 14 : 30).padding(.bottom, 12)
    }

    private var dock: some View {
        HStack(spacing: width < 800 ? 1 : 5) {
            StudioControl("gearshape", "设置  ⌘,", size: 17) { model.host?.showSettings() }
            if model.selection.isEmpty || width > 1160 {
                BoardPopup(model: model, menu: .add)
                StudioControl("square.and.pencil", "新建便笺  ⌘N", size: 17) { model.startEdit(.addNote) }
            }
            if !model.items.isEmpty {
            if !model.selection.isEmpty {
                StudioControl("list.clipboard", "多选托盘  ⇧⌘C", size: 17) { model.makeChecklist(model.selected) }
                StudioControl("pencil.line", "关联所选资料写续记") { model.writeAbout(model.selected) }
            } else if model.current.isInbox {
                StudioControl("line.3.horizontal.decrease.circle", "整理暂存区") { model.showOrganizer() }
            }
            StudioControl("eye", "快速查看  空格", size: 18) { model.look() }
            StudioControl("clock.arrow.circlepath", "续记  ⌘R", size: 17) { model.push(.timeline) }
            if width > 680 {
                divider
                if model.selectionInStack && width > 850 {
                    StudioAction("拆开", "square.stack.3d.up.slash") { model.unstackSelection() }
                        .help("拆开叠放，恢复原来的摆放位置  ⇧⌘G")
                }
                BoardPopup(model: model, menu: .layout)
                if !model.selection.isEmpty {
                    BoardPopup(model: model, menu: .more)
                }
            }
            } else {
                StudioControl("clock.arrow.circlepath", "续记  ⌘R", size: 17) { model.push(.timeline) }
            }
            if width > 590 {
                divider
                if !model.selection.isEmpty {
                    MoveShortcut(model: model, cards: model.selected).tint(.white)
                    if width > 925 && (!model.selectionInStack || width > 1100) {
                        StudioAction("新建工作夹", "folder.badge.plus", primary: true) { model.folderForm(.save) }
                    }
                } else if model.items.isEmpty {
                    StudioAction("新建工作夹", "folder.badge.plus", primary: true) { model.folderForm(.new) }
                } else if model.current.isInbox {
                    StudioAction("存为工作夹", "folder.badge.plus", primary: true) { model.folderForm(.save) }
                } else {
                    StudioAction("写续记", "pencil.line", primary: true) { model.startEdit(.addEntry) }
                }
            }
        }.padding(7).frosted(27, tint: 0.46)
    }
    private var divider: some View {
        Rectangle().fill(.white.opacity(0.24)).frame(width: 0.7, height: 19).padding(.horizontal, 4)
    }
}

@MainActor
final class ZoomReadout: ObservableObject {
    @Published var percentage: Int = 100
}

struct ZoomTools: View {
    let model: Workspace
    @ObservedObject var readout: ZoomReadout
    var compact = false
    var body: some View {
        HStack(spacing: 0) {
            StudioControl("minus", "缩小，继续缩小查看工作夹  ⌘−", side: 32, size: 13) { model.zoom(1 / 1.15) }
            Button {
                let viewport = model.boardSize
                let ratio = 1 / model.camera.zoom
                model.camera = model.camera.scaled(ratio, around: CGPoint(x: viewport.width / 2, y: viewport.height / 2))
                model.saveSoon()
            } label: {
                Text("\(readout.percentage)%").monospacedDigit().font(.system(size: 13, weight: .medium)).frame(
                    width: 44, height: 32)
            }.buttonStyle(.plain).help("实际大小")
            StudioControl("plus", "放大  ⌘+", side: 32, size: 13) { model.zoom(1.15) }.disabled(readout.percentage >= 200)
            if !compact { Rectangle().fill(.white.opacity(0.2)).frame(width: 0.7, height: 17).padding(.horizontal, 5) }
            StudioControl("viewfinder", "显示全部  ⌘0", side: 32, size: 15) { model.fitBoard() }
        }.padding(.vertical, 5).padding(.horizontal, 6).frosted(22, tint: 0.36)
    }
}

enum BoardMenu: String {
    case add = "添加文件或插件"
    case layout = "排列"
    case more = "更多操作"

    var symbol: String {
        switch self {
        case .add: return "plus"
        case .layout: return "square.grid.2x2"
        case .more: return "ellipsis"
        }
    }
}

/// The entire icon cell is a native button. An icon-sized borderless
/// SwiftUI menu can otherwise receive clicks only on the glyph.
private struct BoardPopup: View {
    let model: Workspace
    let menu: BoardMenu
    @State private var hover = false

    var body: some View {
        Image(systemName: menu.symbol)
            .font(.system(size: menu == .add ? 18 : 16, weight: menu == .more ? .semibold : .medium))
            .foregroundStyle(.white).accessibilityHidden(true)
            .frame(width: 38, height: 38)
            .background(.white.opacity(hover ? 0.14 : 0), in: Circle())
            .overlay { BoardPopupControl(model: model, menu: menu) }
            .onHover { hover = $0 }
    }
}

private struct BoardPopupControl: NSViewRepresentable {
    let model: Workspace
    let menu: BoardMenu

    func makeNSView(context: Context) -> BoardPopupButton { BoardPopupButton() }

    func updateNSView(_ button: BoardPopupButton, context: Context) {
        button.model = model
        button.kind = menu
        switch menu {
        case .add:
            button.identifier = NSUserInterfaceItemIdentifier("LayerAdd")
            button.toolTip = menu.rawValue
        case .layout:
            button.identifier = NSUserInterfaceItemIdentifier("LayerArrange")
            button.toolTip = "排列卡片、调整大小或叠放所选"
        case .more:
            button.identifier = NSUserInterfaceItemIdentifier("LayerMore")
            button.toolTip = "所选资料的更多操作"
        }
        button.setAccessibilityLabel(menu.rawValue)
        button.setAccessibilityRole(.popUpButton)
    }
}

final class BoardPopupButton: NSButton {
    weak var model: Workspace?
    var kind: BoardMenu = .layout

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        title = ""
        isBordered = false
        isTransparent = true
        target = self
        action = #selector(showCommands)
    }
    required init?(coder: NSCoder) { fatalError("Layer controls are created in code") }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc private func showCommands() {
        guard let menu = model?.host?.footerMenu(kind), !menu.items.isEmpty else { return }
        let anchor = NSPoint(x: bounds.minX, y: isFlipped ? bounds.minY - 10 : bounds.maxY + 10)
        menu.popUp(positioning: menu.items.last, at: anchor, in: self)
    }
}

struct WindowMover: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { MoveView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
    final class MoveView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: event) }
        }
    }
}

struct CanvasBridge: NSViewRepresentable {
    @ObservedObject var model: Workspace
    func makeNSView(context: Context) -> CanvasView {
        let canvas = CanvasView()
        canvas.model = model
        model.canvas = canvas
        return canvas
    }
    func updateNSView(_ v: CanvasView, context: Context) {
        v.sync()
    }
}
