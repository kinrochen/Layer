import AppKit
import LayerCore
import SwiftUI

struct MainView: View {
    @ObservedObject var model: Workspace
    let kind: Surface
    var body: some View {
        ZStack {
            if kind == .board { StudioAtmosphere(model: model) }
            if kind == .tray {
                Tray(model: model)
                    .opacity(model.underlyingPage == nil ? 1 : 0)
                    .allowsHitTesting(model.underlyingPage == nil)
                    .accessibilityHidden(model.underlyingPage != nil)
            } else {
                Board(model: model)
                    .blur(radius: model.underlyingPage == nil || model.underlyingPage == .gallery ? 0 : 7)
            }
            if kind == model.surface, let page = model.underlyingPage, !(kind == .board && page == .gallery) {
                if kind == .board {
                    Color.black.opacity(0.35).contentShape(Rectangle()).onTapGesture { model.back() }
                }
                let note = page == .draft && model.editingNote
                Group {
                    if note, let draft = model.editor {
                        NoteEditor(model: model).id(draft.key)
                            .clipShape(RoundedRectangle(cornerRadius: kind == .board ? 24 : 20, style: .continuous))
                    } else {
                        PageContent(model: model, page: page, onBoard: kind == .board)
                    }
                }
                    .id(page.identity)
                    .frame(
                        maxWidth: kind == .board ? (note ? (model.noteMode == .split ? 1120 : 872) : page.width) : .infinity,
                        maxHeight: kind == .board ? (note ? 736 : model.pageHeight(page, onBoard: true)) : .infinity
                    )
                    .background {
                        if kind == .board {
                            FrostedPanel(radius: 24, inWorkspace: true).shadow(
                                color: .black.opacity(0.23), radius: 27, y: 10)
                        }
                    }
                    .padding(kind == .board ? 22 : 0)
                    .padding(kind == .board ? model.stageInsets : EdgeInsets())
            }
            if kind == model.surface, model.previewID != nil {
                Color.black.opacity(kind == .board ? 0.43 : 0.12).contentShape(Rectangle()).onTapGesture {
                    model.back()
                }
                .accessibilityHidden(true)
            }
            if kind == model.surface, let text = model.dropText {
                DropPlate(name: model.current.name, description: text, invalid: model.dropInvalid)
                    .frame(maxWidth: kind == .board ? 440 : .infinity, maxHeight: 252)
                    .shadow(color: .black.opacity(0.17), radius: 26, y: 11)
                    .padding(12).allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, kind == .tray ? 18 : 0)
        .background { if kind == .tray { FrostedPanel() } }
        .overlay(alignment: .top) {
            if kind == .tray && model.previewID == nil { TrayGrip(model: model) }
        }
        .ignoresSafeArea()
        .foregroundStyle(Ink.primary)
        .tint(Ink.accent)
    }
}

struct Tray: View {
    @ObservedObject var model: Workspace
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                if model.returnToSearch != nil {
                    ToolButton("chevron.backward", "返回搜索结果", side: 28) { model.resumeSearch() }
                } else if model.readingAnchor != nil {
                    ToolButton("chevron.backward", "返回相关资料", side: 28) { model.returnToReading() }
                }
                TitleSwitch(model: model)
                TrayMoveZone(model: model).frame(minWidth: 3, maxWidth: .infinity).frame(height: 33)
                    .layoutPriority(-1).accessibilityHidden(true)
                ToolButton("magnifyingglass", "搜索  ⌘F", point: 16) { model.beginSearch() }
                ToolButton(model.pinned ? "pin.fill" : "pin", model.pinned ? "取消固定" : "固定托盘", active: model.pinned) {
                    model.pinned.toggle()
                }
                ToolButton("xmark", "收起  Esc", point: 13) { model.collapse() }
            }.padding(.leading, 14).padding(.trailing, 12).padding(.top, 1)
            if let folder = model.resumeFolder {
                ResumeProject(model: model, folder: folder)
                    .padding(.horizontal, 11).padding(.vertical, 9).paper(radius: 12)
                    .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 3)
            }
            if !model.items.isEmpty || !model.current.isInbox || model.report != nil {
                VStack(spacing: 5) {
                    if !model.current.isInbox || !model.currentNotes.isEmpty {
                        CurrentNote(model: model).padding(.top, 8)
                    }
                    HStack(spacing: 4) {
                        if !model.selection.isEmpty {
                            Button {
                                model.selection.removeAll()
                                model.saveSoon()
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "checkmark.circle.fill")
                                    Text("已选 \(model.selection.count) 项")
                                }.layerText(12, .medium, Ink.accent).frame(minHeight: 28)
                            }.buttonStyle(.plain).help("取消选择")
                        } else if let latest = model.items.first {
                            Text(latest.created.relativeLabel == "刚刚" ? "刚刚放入" : latest.created.relativeLabel + "放入")
                            Text(" · ").accessibilityHidden(true)
                            Text("共 \(model.items.count) 项")
                        } else {
                            Text(model.introduction ? "第一次使用" : "共 0 项")
                        }
                        Spacer(minLength: 0)
                        if model.current.isInbox && !model.items.isEmpty {
                            ToolButton("line.3.horizontal.decrease.circle", "整理暂存区", side: 27, point: 15) {
                                model.showOrganizer()
                            }
                        }
                        if model.report != nil {
                            ToolButton("exclamationmark.circle", "查看上次投放详情", side: 28, point: 14) { model.push(.report) }
                        }
                        if !model.selection.isEmpty {
                            ToolButton("list.clipboard", "多选托盘  ⇧⌘C", side: 28, point: 14) {
                                model.makeChecklist(model.selected)
                            }
                            MenuGlyph { CardCommands(model: model, cards: model.selected) }
                        }
                        AddMenu(model: model)
                    }.layerText(12, .regular, Ink.secondary).padding(.top, model.current.isInbox ? 4 : 2)
                }.padding(.horizontal, 17).padding(.bottom, 6)
            }
            if model.importing > 0 {
                SavingBar(model: model).padding(.horizontal, 16).padding(.bottom, 8)
            } else if model.recognition != nil && model.page == nil {
                RecognitionBar(model: model).padding(.horizontal, 16).padding(.bottom, 8)
            } else if let notice = model.notice, model.page == nil {
                NoticeBar(model: model, notice: notice).padding(.horizontal, 16).padding(.bottom, 8)
            }
            if model.boardEmpty {
                GeometryReader { geometry in
                    ScrollView {
                        BlankSlate(model: model).frame(minHeight: geometry.size.height)
                            .background(TrayMoveZone(model: model).accessibilityHidden(true))
                    }.scrollBounceBehavior(.basedOnSize)
                }
            } else {
                trayList
            }
            HStack(spacing: 10) {
                if model.boardEmpty && model.current.isInbox {
                    if model.introduction {
                        Pill("跳过引导", style: .quiet, height: 30) {
                            model.finishLesson()
                        }
                    } else {
                        Button("试用示例") { model.sampleFolder() }
                            .layerText(13, .medium, Ink.secondary)
                            .padding(.horizontal, 6).buttonStyle(.plain).disabled(model.importing != 0)
                    }
                    TrayMoveZone(model: model).frame(minWidth: 4, maxWidth: .infinity).frame(height: 34)
                        .accessibilityHidden(true)
                } else if !model.selection.isEmpty {
                    MoveShortcut(model: model, cards: model.selected)
                    TrayButton(
                        name: model.preferences.width >= 350 ? "新建工作夹" : "新建", symbol: "folder.badge.plus", fill: true
                    ) { model.folderForm(.save) }
                } else if model.current.isInbox {
                    TrayButton(name: "存为工作夹", symbol: "folder", fill: true) { model.folderForm(.save) }
                        .disabled(model.items.isEmpty)
                } else {
                    TrayButton(name: "写续记", symbol: "square.and.pencil", fill: true) { model.startEdit(.addEntry) }
                }
                TrayButton(name: "进入空间", symbol: "rectangle.3.group", prominent: !model.items.isEmpty) {
                    model.changeSurface()
                }.help("在工作台中并排查看  ⌘B")
            }.padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 16)
        }
        .allowsHitTesting(model.page == nil)
        .disabled(model.page != nil)
        .accessibilityHidden(model.page != nil)
    }
    var trayList: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(model.pluginFrames) { placement in
                        Button { model.locatePlugin(placement.id) } label: {
                            HStack {
                                Label(model.pluginTitle(placement), systemImage: "puzzlepiece.extension")
                                    .layerText(14, .medium).lineLimit(1)
                                Spacer()
                                Text("在空间打开").layerText(12, .regular, Ink.accent)
                                Image(systemName: "arrow.up.right").font(.system(size: 11))
                            }.padding(13).paper()
                        }.buttonStyle(.plain)
                    }
                    ForEach(model.items) { card in
                        TrayCard(model: model, card: card)
                            .opacity(model.mainTransitionID == card.id ? 0 : 1)
                            .id(card.id)
                    }
                }.padding(.horizontal, 16).padding(.vertical, 4)
                    .background(TrayMoveZone(model: model).accessibilityHidden(true))
                    .background(ScrollMemory(model: model, token: model.scrollRequest))
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: model.scrollRequest, initial: true) { _, _ in
                guard let id = model.jump else { return }
                DispatchQueue.main.async {
                    reader.scrollTo(id, anchor: model.items.first?.id == id ? .top : nil)
                    model.jump = nil
                }
            }
        }
    }
}

struct CurrentNote: View {
    @ObservedObject var model: Workspace
    var body: some View {
        Button {
            model.push(.timeline)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: model.current.archived ? "archivebox" : "clock.arrow.circlepath")
                Text(model.currentNotes.first?.body ?? "下次从哪里继续？")
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward").font(.system(size: 10, weight: .medium))
            }.layerText(13, .medium, Ink.secondary).padding(.horizontal, 9).frame(height: 32)
                .background(Ink.paper.opacity(0.56), in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(ButtonInk())
            .help(model.currentNotes.first?.body ?? "追加续记")
    }
}

struct TrayCard: View {
    @ObservedObject var model: Workspace
    let card: Card
    @State private var hover = false
    @State private var settled = false
    private var arriving: Bool {
        guard !settled, let arrival = model.arrivals, arrival.ids.contains(card.id) else { return false }
        return ProcessInfo.processInfo.systemUptime - arrival.time < 0.16
    }
    var selected: Bool { model.selection.contains(card.id) }
    var scale: CGFloat { model.preferences.textScale }
    var missing: Bool { model.offline.contains(card.id) }
    var secondary: String {
        if missing { return "原件暂不可用" }
        if card.kind == .file {
            if let pixels = card.original?.pixels, pixels.isValid && scale <= 1.25 && model.preferences.width >= 350 {
                return "\(pixels.width) × \(pixels.height)  ·  仅引用"
            }
            return card.extensionLabel + "  ·  仅引用"
        }
        if card.kind == .link { return "\(card.host ?? card.body)   ·   网址" }
        return card.kind.label + "   ·   " + card.created.relativeLabel
    }
    private var contents: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let image = card.image {
                Photo(file: image, paths: model.paths)
                    .frame(height: max(135, (model.preferences.width - 46) * 0.5))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .padding([.top, .horizontal], 7)
                HStack(spacing: 7) {
                    Image(systemName: "photo").font(.system(size: 14)).foregroundStyle(Ink.secondary)
                    Text(card.title).layerText(14 * scale, .semibold).lineLimit(scale > 1 ? 2 : 1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Color.clear.frame(width: 62, height: 30)
                }.padding(.leading, 14).padding(.trailing, 9).padding(.vertical, 6)
            } else {
                HStack(spacing: 11) {
                    if card.kind == .file {
                        FileThumbnail(card: card, missing: missing, compact: true).frame(width: 43, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
                    } else {
                        FileBadge(kind: card.kind, size: 36, unavailable: missing)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(card.title).layerText(14 * scale, .semibold).lineLimit(
                            scale > 1.25 ? 4 : (card.kind.isText ? 2 : 1)
                        )
                        .truncationMode(card.kind == .file ? .middle : .tail)
                        .fixedSize(horizontal: false, vertical: true)
                        Text(secondary).layerText(12 * scale, .regular, missing ? Ink.warning : Ink.secondary)
                            .lineLimit(scale > 1.25 ? 2 : 1).truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    Color.clear.frame(width: 62, height: 30)
                }.padding(.leading, 14).padding(.trailing, 9).padding(.vertical, 13).frame(minHeight: 70)
            }
        }
        .frame(maxWidth: .infinity)
    }
    private var moreMenu: some View {
        HStack(spacing: 1) {
            ToolButton("eye", "快速查看  空格", side: 29, point: 14) { model.look(card.id) }
            MenuGlyph("ellipsis", "「\(card.title)」的操作") {
                CardCommands(model: model, cards: selected ? model.selected : [card])
            }
        }.padding(.trailing, 9).padding(.bottom, card.image == nil ? 0 : 6)
    }
    private var tile: some View {
        contents
            .background {
                GlassRow(selected: selected, hover: hover)
            }
            .background(HeroFrame(id: card.id, model: model))
            .overlay { PickUpArea(model: model, card: card).help(card.title) }
            .overlay(alignment: card.image == nil ? .trailing : .bottomTrailing) { moreMenu }
    }
    var body: some View {
        tile
            .overlay(alignment: .topLeading) {
                if selected { MarkedSelection().offset(x: -3, y: -3).allowsHitTesting(false) }
            }
            .opacity(arriving ? 0.1 : 1)
            .scaleEffect(arriving && !Motion.reduced ? 0.975 : 1, anchor: .top)
            .onAppear {
                if arriving { withAnimation(Motion.ease()) { settled = true } }
            }
            .onHover { inside in
                hover = inside
                if inside { model.trayHover = card.id } else if model.trayHover == card.id { model.trayHover = nil }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                "\(card.kind.label)，\(card.title)，\(model.current.name)，\(missing ? "原件暂不可用" : card.kind == .file ? "仅引用" : "已保存")"
            )
            .accessibilityAddTraits(selected ? [.isSelected, .isButton] : [.isButton])
            .accessibilityAction { model.select(card.id) }
            .accessibilityAction(named: "复制") { model.copy([card]) }
            .accessibilityAction(named: "预览") { model.look(card.id) }
            .accessibilityAction(named: "移动到工作夹") { model.moveForm([card]) }
            .accessibilityAction(named: "移除") { model.askRemoval(.items([card.id])) }
    }
}

struct CardCommands: View {
    @ObservedObject var model: Workspace
    let cards: [Card]
    var body: some View {
        if cards.count == 1, let c = cards.first {
            Button("预览") { model.look(c.id) }
            if c.kind == .link { Button("在浏览器中打开") { model.openItem(c) } }
            if c.kind == .file {
                Button("打开原件") { model.openItem(c) }
                Button("在 Finder 中显示") { model.openItem(c, inFinder: true) }
                Button("重新定位…") { model.reconnect(c.id) }
                if model.offline.contains(c.id) { Button("重试") { model.checkOriginals() } }
            }
            Button(c.kind == .note ? "编辑便笺…" : "编辑标题与备注…") { model.startEdit(.editCard, for: c.id) }
            if !model.current.isInbox {
                Button(model.current.coverID == c.id ? "恢复自动封面" : "设为工作夹封面") {
                    model.chooseCover(model.current.coverID == c.id ? nil : c)
                }
            }
            Divider()
        }
        if cards.contains(where: { $0.kind == .image }) {
            if model.recognition != nil {
                Button("取消识别") { model.cancelRecognition() }
            } else {
                Button("识别图中文字…") { model.recognize(cards) }
            }
        }
        Button(cards.count == 1 ? "复制" : "复制所选 \(cards.count) 项") { model.copy(cards) }
        Button("找相关资料…") { model.read(cards, action: .related) }
        Button("摘录提要…") { model.read(cards, action: .summary) }
        Button("打开多选托盘") { model.makeChecklist(cards) }
        Button("关联所选资料写续记…") { model.writeAbout(cards) }
        if cards.count == 1 {
            Button("查看关联续记…") { model.push(.references(cards[0].id)) }
        }
        Button("导出所选…") { model.export(cards) }
        Divider()
        Button("移动到…") { model.moveForm(cards) }
        Button("存为工作夹…") {
            model.selection = Set(cards.map(\.id))
            model.folderForm(.save)
        }
        Divider()
        Button("移到最近删除", role: .destructive) { model.askRemoval(.items(cards.map(\.id))) }
    }
}
