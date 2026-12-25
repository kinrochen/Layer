import LayerCore
import SwiftUI

/// The tab, contents and front lip are separate so that the actual contents
/// can rise out of the folder under the pointer. Coordinates scale with the folder.
private struct FolderBack: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        var path = Path()
        path.move(to: CGPoint(x: 0, y: 0.14 * h))
        path.addQuadCurve(to: CGPoint(x: 0.083 * w, y: 0), control: .zero)
        path.addLine(to: CGPoint(x: 0.324 * w, y: 0))
        path.addCurve(
            to: CGPoint(x: 0.49 * w, y: 0.116 * h),
            control1: CGPoint(x: 0.41 * w, y: 0), control2: CGPoint(x: 0.40 * w, y: 0.116 * h))
        path.addLine(to: CGPoint(x: 0.92 * w, y: 0.116 * h))
        path.addQuadCurve(to: CGPoint(x: w, y: 0.25 * h), control: CGPoint(x: w, y: 0.116 * h))
        path.addLine(to: CGPoint(x: w, y: 0.86 * h))
        path.addQuadCurve(to: CGPoint(x: 0.92 * w, y: h), control: CGPoint(x: w, y: h))
        path.addLine(to: CGPoint(x: 0.083 * w, y: h))
        path.addQuadCurve(to: CGPoint(x: 0, y: 0.86 * h), control: CGPoint(x: 0, y: h))
        path.closeSubpath()
        return path
    }
}

struct FolderObject: View {
    var cover: Card?
    var stack: [Card] = []
    var paths: LibraryPaths?
    var tint = Color(0x75BBEF)
    var example = false
    var open = false
    var count: Int?
    var active = false
    var symbol: String?
    @State private var light: CGFloat = 0.24
    @Environment(\.accessibilityReduceTransparency) private var reducedTransparency
    private var opaque: Bool {
        #if DEBUG || LAYER_QA
        if Motion.testSolid { return true }
        #endif
        return reducedTransparency || contrast == .increased
    }
    @Environment(\.colorSchemeContrast) private var contrast

    private static let picture = Bundle.main.url(forResource: "Tide", withExtension: "png").flatMap {
        NSImage(contentsOf: $0)
    }
    var body: some View {
        GeometryReader { geometry in
            let width = min(geometry.size.width, geometry.size.height * 1.24)
            let scale = width / 260
            let raised = open && !Motion.reduced
            ZStack(alignment: .bottom) {
                Ellipse().fill(Color.black.opacity(0.38)).frame(width: width * 0.95, height: 19 * scale)
                    .blur(radius: 11 * scale).offset(y: 7 * scale)
                FolderBack()
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.82), tint.opacity(0.55), tint.opacity(0.82)],
                            startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .overlay(FolderBack().stroke(GlassSurface.rim, lineWidth: max(0.75, 1.4 * scale)))
                    .frame(width: width * 0.956, height: 167 * scale)
                    .shadow(color: .black.opacity(0.2), radius: 13 * scale, y: 7 * scale)
                if let second = stack.dropFirst(2).first {
                    paper(second, scale: scale, fallback: true)
                        .frame(width: 179 * scale, height: 125 * scale)
                        .rotationEffect(.degrees(raised ? -17 : -8)).offset(x: -22 * scale, y: (raised ? -89 : -72) * scale)
                }
                if example || stack.count > 1 {
                    paper(stack.dropFirst().first, scale: scale, fallback: true)
                        .frame(width: 167 * scale, height: 136 * scale)
                        .rotationEffect(.degrees(raised ? 15 : 9))
                        .offset(x: (raised ? 38 : 32) * scale, y: (raised ? -92 : -73) * scale)
                }
                if example || cover != nil {
                    paper(cover, scale: scale, fallback: false)
                        .frame(width: 195 * scale, height: 136 * scale)
                        .rotationEffect(.degrees(raised ? -10 : -5))
                        .offset(x: (raised ? -28 : -17) * scale, y: (raised ? -87 : -58) * scale)
                }
            }.frame(width: width, height: 210 * scale, alignment: .bottom)
                .overlay(alignment: .bottom) {
                    let shape = RoundedRectangle(cornerRadius: 21 * scale, style: .continuous)
                    ZStack {
                        if opaque {
                            shape.fill(tint).overlay(shape.fill(Color(0x0A2142).opacity(0.62)))
                        } else {
                            if #available(macOS 26, *) {
                                Color.clear.glassEffect(.regular.tint(tint.opacity(0.24)), in: shape)
                            } else {
                                shape.fill(.ultraThinMaterial).opacity(0.84)
                            }
                            shape.fill(
                                LinearGradient(
                                    stops: [
                                        .init(color: .white.opacity(0.26), location: 0),
                                        .init(color: tint.opacity(0.45), location: 0.36),
                                        .init(color: tint.opacity(0.64), location: 1)
                                    ], startPoint: .topLeading, endPoint: .bottomTrailing))
                            shape.fill(
                                RadialGradient(
                                    colors: [.white.opacity(open ? 0.30 : 0.16), .clear],
                                    center: UnitPoint(x: light, y: -0.16), startRadius: 0, endRadius: width * 0.55))
                            shape.fill(
                                LinearGradient(
                                    colors: [.white.opacity(0.14), .clear, .black.opacity(0.17)], startPoint: .top,
                                    endPoint: .bottom))
                            if count != nil {
                                shape.fill(
                                    RadialGradient(
                                        colors: [Color(0x0A2642).opacity(0.52), .clear],
                                        center: UnitPoint(x: 0.14, y: 0.86), startRadius: 0, endRadius: width * 0.47))
                            }
                        }
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.92), .white.opacity(0.24), .white.opacity(0.48)],
                                startPoint: .top, endPoint: .bottom), lineWidth: max(0.8, 1.3 * scale))
                        if let symbol {
                            Image(systemName: symbol).font(.system(size: 34 * scale, weight: .regular)).foregroundStyle(
                                .white.opacity(0.87)
                            )
                            .shadow(color: .black.opacity(0.12), radius: 3 * scale, y: 1 * scale)
                        } else if let count {
                            HStack(spacing: 5 * scale) {
                                Image(systemName: active ? "checkmark.circle.fill" : "square.3.layers.3d")
                                Text("\(count)").monospacedDigit()
                            }.font(.system(size: 15 * scale, weight: .semibold)).foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.24), radius: 3 * scale, y: 1 * scale)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(
                                    16 * scale)
                        }
                    }.frame(width: width, height: (raised ? 68 : 84) * scale)
                        .shadow(color: .black.opacity(0.16), radius: 8 * scale, y: 2 * scale)
                }
                .rotation3DEffect(
                    .degrees(raised && !opaque ? Double(light - 0.5) * 7 : 0),
                    axis: (x: 0, y: 1, z: 0), anchor: .center, perspective: 0.4
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(Motion.ease(0.29), value: open)
                .animation(Motion.ease(0.14), value: light)
                .onContinuousHover { phase in
                    guard !Motion.reduced && !opaque else { return }
                    let coordinate: CGFloat
                    switch phase {
                    case .active(let position): coordinate = min(1, max(0, position.x / max(1, geometry.size.width)))
                    case .ended: coordinate = 0.24
                    }
                    let step = (coordinate * 18).rounded() / 18
                    if step != light { light = step }
                }
        }.aspectRatio(1.24, contentMode: .fit).accessibilityHidden(true)
    }

    @ViewBuilder private func paper(_ card: Card?, scale: CGFloat, fallback: Bool) -> some View {
        let radius = max(3, 9 * scale)
        let page = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            if let card, let paths, let file = card.image {
                Photo(file: file, paths: paths).clipShape(RoundedRectangle(cornerRadius: radius * 0.56))
                    .padding(5 * scale).padding(.bottom, 8 * scale)
            } else if let card, card.kind == .file {
                FileThumbnail(card: card).padding(5 * scale)
            } else if let card {
                VStack(alignment: .leading, spacing: 6 * scale) {
                    Image(systemName: card.kind.symbol).font(.system(size: 12 * scale))
                    Text(card.kind == .link ? card.title : String(card.body.prefix(90)))
                        .font(.system(size: 14 * scale, weight: .medium)).lineLimit(4).lineSpacing(3 * scale)
                        .multilineTextAlignment(.leading)
                }.foregroundStyle(Color(0x483D2A)).padding(14 * scale).frame(
                    maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading
                )
                .background(card.kind.isText ? Color(0xFDE6B0) : Color(0xF6F5EF))
            } else if !fallback, let image = Self.picture {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    .clipShape(RoundedRectangle(cornerRadius: radius * 0.52)).padding(5 * scale).padding(
                        .bottom, 10 * scale)
            } else {
                VStack(alignment: .leading, spacing: 10 * scale) {
                    ForEach([86, 131, 110, 129, 73], id: \.self) { w in
                        Capsule().fill(Color(0xA78036).opacity(0.29)).frame(width: CGFloat(w) * scale, height: 4 * scale)
                    }
                }.padding(15 * scale).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(Color(0xFFE7B2))
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(0xFCFAF7)).clipShape(page)
            .overlay(page.strokeBorder(.white.opacity(0.83), lineWidth: max(0.4, 0.9 * scale)))
            .shadow(color: .black.opacity(0.24), radius: 9 * scale, x: 0, y: 4 * scale)
    }
}

struct StudioWelcome: View {
    @ObservedObject var model: Workspace
    @State private var hover = false
    var body: some View {
        GeometryReader { proxy in
            let short = proxy.size.height < 465
            let recent = model.current.isInbox ? model.orderedFolders.prefix(3) : []
            let content = VStack(spacing: 0) {
                if !short {
                    FolderObject(example: true, open: hover, symbol: "arrow.down")
                        .frame(height: min(proxy.size.height * 0.32, 205)).padding(.bottom, 31)
                        .contentShape(Rectangle())
                        .onHover { hover = $0 }
                        .onTapGesture { model.addFiles() }
                        .help("添加文件…")
                }
                Text(model.current.isInbox ? "把资料拖到这里" : "往「\(model.current.name)」里放点资料")
                    .font(.system(size: short ? 23 : 29, weight: .semibold)).lineLimit(2).multilineTextAlignment(.center)
                    .overWallpaper()
                HStack(spacing: 6) {
                    Text("图片、文件、文字或链接，也可以按")
                    Text("⌘ V").font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 7).frame(height: 23)
                        .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.4), lineWidth: 0.8))
                    Text("粘贴")
                }.font(.system(size: 15)).foregroundStyle(.white.opacity(0.96)).overWallpaper().padding(.top, 12)
                HStack(spacing: 9) {
                    PluginAddMenu(model: model, welcome: true)
                    StudioAction("写便笺", "square.and.pencil") { model.startEdit(.addNote) }
                }.padding(6).frosted(25, tint: 0.5).environment(\.colorScheme, .dark).padding(.top, 24)
                if model.current.isInbox && recent.isEmpty {
                    Button {
                        model.sampleFolder()
                    } label: {
                        HStack(spacing: 5) {
                            Text("看看「潮汐影展」示例")
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium))
                        }.font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.94)).overWallpaper()
                            .frame(height: 32)
                    }.buttonStyle(.plain).padding(.top, 12).disabled(model.importing != 0)
                }
                if !recent.isEmpty && !short {
                    HStack(spacing: 18) {
                        Text("最近").foregroundStyle(.white.opacity(0.68))
                        ForEach(recent) { folder in
                            Button {
                                model.enterStudio(folder.id)
                            } label: {
                                HStack(spacing: 8) {
                                    FolderCover(card: model.state.cover(folder.id), paths: model.paths)
                                        .frame(width: 34, height: 25).clipShape(RoundedRectangle(cornerRadius: 6))
                                    Text(folder.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: 115)
                                }
                            }.buttonStyle(.plain)
                        }
                    }.font(.system(size: 13, weight: .medium)).overWallpaper().padding(.top, 30)
                }
            }
            content.frame(maxWidth: min(710, proxy.size.width - 48))
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}
