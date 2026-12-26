import AppKit
import LayerCore
import SwiftUI

struct TrashPage: View {
    @ObservedObject var model: Workspace
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                Text("移除的资料保留 30 天，之后在启动时彻底清理。Finder 原件始终保留。")
                    .layerText(13, .regular, Ink.secondary).lineSpacing(3).padding(.bottom, 6)
                if model.state.trash.isEmpty {
                    SimpleEmpty(symbol: "trash", title: "最近删除为空", detail: "移除的资料、插件位置、工作夹和续记会出现在这里。")
                }
                ForEach(model.state.trash) { item in
                    let fallback = item.folderID.map { model.state.folder($0) == nil } ?? false
                    let days = max(0, 30 - (Calendar.current.dateComponents([.day], from: item.date, to: Date()).day ?? 0))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.title).layerText(14, .semibold).lineLimit(3).help(item.title)
                        Text("\(item.label)  ·  \(item.date.relativeLabel)移除  ·  还剩 \(days) 天")
                            .layerText(12, .regular, Ink.secondary)
                        HStack {
                            Text(
                                fallback
                                    ? "原工作夹已移除，将恢复到暂存区"
                                    : item.folderID.flatMap { model.state.folder($0)?.name } ?? "包含夹内全部资料"
                            )
                            .layerText(12, .regular, fallback ? Ink.warning : Ink.secondary)
                            Spacer(minLength: 4)
                            Pill("恢复", "arrow.uturn.backward", style: .quiet, height: 30) { model.restore(item) }
                        }
                    }.padding(13).paper()
                }
            }.padding(16)
        }
    }
}

struct RemovalPage: View {
    @ObservedObject var model: Workspace
    var permanent: Bool {
        if case .emptyTrash = model.removal { return true }
        return false
    }
    var title: String {
        switch model.removal {
        case .items(let ids): return "移除这 \(ids.count) 项资料？"
        case .folder(let id): return "移除「\(model.state.folders[id]?.name ?? "")」及夹内资料？"
        case .entry: return "移除这条续记？"
        case .emptyTrash: return "彻底清理 \(model.state.trash.count) 条删除记录？"
        default: return "确认移除？"
        }
    }
    var affected: [Card] {
        switch model.removal {
        case .items(let ids): return ids.compactMap { model.state.cards[$0] }
        case .folder(let id): return model.state.list(id)
        case .emptyTrash:
            return model.state.cards.values.filter { $0.deletedAt != nil || model.state.folder($0.folderID) == nil }
        default: return []
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    Image(systemName: permanent ? "exclamationmark.triangle" : "trash").font(
                        .system(size: 28, weight: .medium)
                    ).foregroundStyle(Ink.warning)
                    Text(title).layerText(18, .semibold).fixedSize(horizontal: false, vertical: true)
                    if case .folder(let id) = model.removal {
                        let places = model.state.plugins(in: id)
                        let shared = places.filter { model.state.uses(of: $0.instanceID).count > 1 }.count
                        if !places.isEmpty {
                            Text("插件仍会保留。\(places.count - shared) 份独立数据随工作夹移入最近删除，另有 \(shared) 份在其他空间继续使用。")
                                .layerText(13, .medium, Ink.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if !affected.isEmpty { SummaryStrip(cards: affected, paths: model.paths) }
                    Text(
                        permanent
                            ? "将清理这些记录、失去所有引用的插件数据和图片副本，并清空撤销历史。此操作无法撤销，不会删除 Finder 原件。"
                            : "移除后可在「最近删除」中恢复，保留 30 天。Finder 中的原件不会被改动。"
                    )
                    .layerText(14, .regular, Ink.secondary).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                }.padding(20)
            }
            HStack {
                Pill("取消", fill: true) { model.back() }.keyboardShortcut(.cancelAction)
                Pill(permanent ? "彻底清空" : "移除", "trash", style: .destructive, fill: true) { model.removeConfirmed() }
            }.padding(16)
        }
    }
}

struct ReportPage: View {
    @ObservedObject var model: Workspace
    var body: some View {
        if let issue = model.report {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        let batch = issue.batch
                        Text(issue.pending != nil ? "写入未完成" : batch.summary).layerText(15, .semibold)
                        let target = model.state.folder(issue.target)?.name ?? issue.destination.sample?.name
                        Text("目标  ·  " + (target ?? "原工作夹已移除")).layerText(12, .regular, Ink.secondary)
                        if let pending = issue.pending {
                            let help = target == nil ? "请先从最近删除中恢复原工作夹。" : "请检查可用空间或另存到其他位置。"
                            Text("\(pending.accepted.count) 项仍在暂存，退出应用后无法保留。" + help)
                                .layerText(13, .medium, Ink.warning).lineSpacing(4)
                            HStack {
                                Pill("重试保存", style: .accent) { model.retry() }
                                Pill("另存…") { model.savePending(pending) }
                            }
                        }
                        if !batch.duplicates.isEmpty {
                            SectionLabel("已存在")
                            ForEach(Array(batch.duplicates.enumerated()), id: \.element.card.id) { index, d in
                                if batch.duplicateIDs.indices.contains(index),
                                    let card = model.state.cards[batch.duplicateIDs[index]],
                                    card.deletedAt == nil, model.state.folder(card.folderID) != nil
                                {
                                    Button {
                                        model.open(card.folderID)
                                        model.select(card.id)
                                        model.reveal(card.id)
                                    } label: {
                                        HStack {
                                            Label(d.card.title, systemImage: "doc.on.doc").lineLimit(2).layerText(14)
                                            Spacer()
                                            Text("定位").layerText(13, .medium, Ink.accent)
                                        }.padding(12).paper()
                                    }.buttonStyle(.plain)
                                } else {
                                    Label("原条目已移除", systemImage: "trash").layerText(14).frame(
                                        maxWidth: .infinity, alignment: .leading
                                    ).padding(12).paper()
                                }
                            }
                            Pill("仍然添加 \(batch.duplicates.count) 项", style: .regular, fill: true) {
                                model.forceDuplicates()
                            }
                        }
                        if !batch.failures.isEmpty {
                            SectionLabel("未能放入")
                            ForEach(batch.failures) { failure in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(failure.input.label).lineLimit(2).layerText(14, .semibold)
                                    Text(failure.reason).layerText(13, .regular, Ink.warning).lineSpacing(3)
                                    if failure.canReference {
                                        Pill("改为仅引用", style: .quiet, height: 30) { model.referenceInstead(failure) }
                                    }
                                }.padding(13).frame(maxWidth: .infinity, alignment: .leading).paper()
                            }
                            Pill("只重试失败项", "arrow.clockwise", style: .regular, fill: true) { model.retry() }
                        }
                        if !batch.added.isEmpty, batch.added.allSatisfy({ model.state.cards[$0] != nil }),
                            let operationID = batch.operationID, model.library.undoID == operationID
                        {
                            Pill("撤销本批", "arrow.uturn.backward", style: .quiet, fill: true) {
                                if model.library.undoID == operationID { model.undo() }
                            }
                        }
                    }.padding(16)
                }
                Pill(model.reportHistory.isEmpty ? "完成" : "查看上一批", style: .accent, fill: true) {
                    if issue.pending == nil
                        || model.host?.confirm("放弃未保存的内容？", detail: "未完成写入的临时副本将被移除。", action: "放弃") == true
                    {
                        model.dismissReport()
                    }
                }.padding(16)
            }
        }
    }
}

struct GuidePage: View {
    @ObservedObject var model: Workspace
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                HStack(spacing: 10) {
                    LayerMark(size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Layer").layerText(21, .semibold)
                        Text("屏幕边缘的私人空间").layerText(13, .regular, Ink.secondary)
                    }
                }
                guide(
                    "快速打开",
                    "把指针停在屏边把手上，默认 0.4 秒打开。单击菜单栏图标或按全局快捷键可打开或收起。直接按住屏边细线或展开的把手拖动，松手贴到最近的可用屏边。右键点菜单栏图标，选择「把手位置与唤起」可微调位置和等待时间。"
                )
                guide("回到空间", "切到其他应用或桌面时，整个空间会留在后台。单击菜单栏图标或按全局快捷键回到原处。点右上角的关闭按钮收起空间，或按 Esc 逐层退出。锁屏、睡眠或切换用户时自动收起。")
                guide("进入空间", "按 ⌘B 在空间和托盘之间切换。⌘1 至 ⌘4 依次打开工作台、工作夹、月份和年份。")
                guide("移动托盘", "拖顶部横条或空白处移动，双击横条回到屏幕边缘。默认会记住手动切换的模式。在「设置 → 通用」选择「紧凑托盘」，每次呼出都会打开托盘。")
                guide("收进来", "拖到屏幕边缘，看到「放入暂存区」再松手。已经打开时，内容会放进标题所示的工作夹。")
                guide("拿出去", "从托盘拖出卡片，或按 ⌘C 复制。按住 ⌘ 点选，⇧ 连选。工作台上把指针移到卡片靠右的箭头，拖给其他应用。")
                guide("回到上次的空间", "再次打开会回到上次选中的工作夹，退出后也会记住。右键点菜单栏图标，选「打开暂存区」可切回暂存区。")
                guide("多选托盘", "选中资料按 ⇧⌘C。点按一项复制，按住拖到其他应用。按住 ⌘ 点选多项，再点选中项复制或一起拖出。点分组标题复制整组。空格预览。")
                guide("关联资料", "选中卡片，从「…」选择「关联所选资料写续记」。打开续记可并排看关联资料，卡片菜单也能反查续记。")
                guide("整理暂存区", "点筛选图标按日期和类型批量选择。点「移到」选择目标，⌘Z 可撤销。⌘J 打开列表，点图钉置顶常用工作夹。")
                guide("从搜索结果取用", "按 ⌘F 查找，点结果旁的复制按钮或拖动箭头。按方向键和 ⌘C 复制高亮项。选中了输入框里的文字时会优先复制选中文字。")
                guide("快速查看", "选中后按空格，或双击资料。← → 翻看，⌘I 显示详情，⌘＋ 和 ⌘－ 缩放，PDF 按 ↑ ↓ 翻页，音视频按 K 播放或暂停。再按空格或 Esc 关闭。搜索时按 ⌘Y。")
                guide("阅读细节", "双击图片或 PDF 单页放大，按住拖动，⌘0 复位。文字和 PDF 按 ⌘F 查找，⌘G 跳到下一处。Word、RTF 和 ODT 先看正文，⇧⌘T 切换系统快速查看。")
                guide("摊开看", "⌘B 切换托盘与工作台。拖空白处框选，拖卡片移动，拖四角改变尺寸。按 ⌥ 暂停吸附，双指滚动平移，捏合缩放，⌘0 显示全部。")
                guide("排列和叠放", "点工作台下方的四格图标，可按网格排开卡片。选中多项按 ⌘G 叠放，空格翻看，⇧⌘G 拆开。")
                guide("时间线", "从工作台继续捏合缩小，可以退到工作夹、月份和年份。悬停翻看，点按进入。")
                guide("按日回看", "在月份中点「按日查看」或按 ⌘↓。用方向键选资料或续记，空格预览，回车定位到工作夹。按 Esc 回到原来的月份。")
                guide("下次继续", "⌘S 存为工作夹，⌘R 打开续记。按 ⌘↩ 提交，Esc 保留草稿并返回。⌘F 查找已保存的资料和续记。")
                guide("保留原件", "PNG、JPEG、HEIC 有本机副本，其他文件仅引用。移除后保留 30 天。设置中可备份资料库和管理存储。")
                VStack(alignment: .leading, spacing: 11) {
                    shortcut("呼出或收起", model.keyConflict ? "菜单栏" : model.preferences.shortcut.label)
                    shortcut("添加文件", "⌘O")
                    shortcut("新建便笺", "⌘N")
                    shortcut("切换工作夹", "⌘J")
                    shortcut("查看全部工作夹", "⇧⌘J")
                    shortcut("预览", "空格 / ⌘Y")
                    shortcut("预览上一个 / 下一个", "← / →")
                    shortcut("叠放 / 拆开", "⌘G / ⇧⌘G")
                    shortcut("切换空间视图", "⌘1…4")
                    shortcut("撤销 / 重做", "⌘Z / ⇧⌘Z")
                    shortcut("移到最近删除", "⌘⌫")
                }.padding(14).paper()
                Pill("试用示例", "folder.badge.plus", style: .accent, fill: true) { model.sampleFolder() }.disabled(
                    model.importing > 0)
                Text("示例会创建独立的「潮汐影展」工作夹，内含虚构网址，可随时整夹移除。")
                    .layerText(12, .regular, Ink.secondary).lineSpacing(3)
            }.padding(18)
        }
    }
    func guide(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).layerText(15, .semibold)
            Text(text).layerText(14).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
        }
    }
    func shortcut(_ name: String, _ keys: String) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text(keys).foregroundStyle(Ink.secondary)
        }.layerText(13)
    }
}
