import AppKit
import LayerCore

/// Board artwork is rendered into small transparent tiles, independent of the viewport.
/// Panning and magnification composite these tiles without laying out all the text on each frame.
@MainActor
enum CardPainter {
    static let margin: Double = 17
    static let ink = NSColor.pair(0x19253B, 0xF2F5FA)
    static let detail = NSColor.pair(0x59647A, 0xBEC8DB)
    static let accent = NSColor.pair(0x3157CA, 0xAFC4FF)
    static let line = NSColor.pair(0x182846, 0xCFDCFF).withAlphaComponent(0.14)
    static let paper = NSColor.pair(0xFFFFFF, 0x292F3D)
    static let warm = NSColor.pair(0x463419, 0xFFF1CD)
    static let ochre = NSColor.pair(0x75581F, 0xFFDEA2)
    static let wheat = NSColor.pair(0xFFF0C8, 0x4B3E29)
    static let warning = NSColor.pair(0x9E462B, 0xFFC6A9)

    static func text(
        _ string: String, rect: CGRect, size: Double, weight: NSFont.Weight = .regular,
        color: NSColor? = nil, wrap: Bool = false, middle: Bool = false, serif: Bool = false, mono: Bool = false
    ) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = wrap ? .byWordWrapping : (middle ? .byTruncatingMiddle : .byTruncatingTail)
        paragraph.lineSpacing = wrap ? size * 0.16 : 0
        let font: NSFont =
            mono
            ? .monospacedSystemFont(ofSize: size, weight: weight)
            : (serif ? NSFont(name: "Songti SC Bold", size: size) : nil) ?? .systemFont(ofSize: size, weight: weight)
        let options: NSString.DrawingOptions =
            wrap
            ? [.usesLineFragmentOrigin, .truncatesLastVisibleLine, .usesFontLeading]
            : [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: color ?? ink, .paragraphStyle: paragraph
        ]
        (string as NSString).draw(with: rect, options: options, attributes: attributes)
    }
    static func icon(_ name: String, center: CGPoint, color: NSColor? = nil, size: Double = 16) {
        guard let original = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return }
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .medium).applying(
            .init(paletteColors: [color ?? detail]))
        let symbol = original.withSymbolConfiguration(config) ?? original
        let r = CGRect(
            x: center.x - symbol.size.width / 2, y: center.y - symbol.size.height / 2,
            width: symbol.size.width, height: symbol.size.height)
        symbol.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    static func fitRect(_ size: CGSize, in area: CGRect) -> CGRect {
        let factor = min(area.width / max(1, size.width), area.height / max(1, size.height))
        let w = size.width * factor, h = size.height * factor
        return CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
    }
    static func render(
        _ card: Card, size: CGSize, photo: NSImage?, lost: Bool, scale: Double, density: Double, file: FilePreview? = nil,
        stack: Int = 1
    ) -> NSImage {
        let surface = CGSize(width: ceil(size.width + margin * 2), height: ceil(size.height + margin * 2))
        let multiplier = max(1, min(density, 2.5))
        guard
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(surface.width * multiplier),
                pixelsHigh: Int(surface.height * multiplier),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0),
            let ctx = NSGraphicsContext(bitmapImageRep: rep)
        else { return NSImage(size: surface) }
        let cg = ctx.cgContext
        cg.translateBy(x: 0, y: CGFloat(rep.pixelsHigh))
        cg.scaleBy(x: multiplier, y: -multiplier)
        cg.translateBy(x: margin, y: margin)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        NSGraphicsContext.current?.imageInterpolation = .high
        if stack > 1 {
            for layer in (1...min(2, stack - 1)).reversed() {
                let offset = Double(layer) * 6
                let rect = CGRect(origin: .zero, size: size).offsetBy(dx: offset, dy: -offset)
                let path = NSBezierPath(roundedRect: rect, xRadius: 19, yRadius: 19)
                NSColor(layer: layer == 1 ? 0x9EB8D6 : 0x6B859F).setFill()
                path.fill()
                NSColor.white.withAlphaComponent(0.75).setStroke()
                path.lineWidth = 0.8
                path.stroke()
            }
        }
        paint(card, in: CGRect(origin: .zero, size: size), photo: photo, lost: lost, scale: scale, file: file)
        if stack > 1 {
            let rect = CGRect(x: 9, y: 9, width: 74, height: 27)
            let plate = NSBezierPath(roundedRect: rect, xRadius: 13.5, yRadius: 13.5)
            NSColor(layer: 0x18283E, alpha: 0.93).setFill()
            plate.fill()
            NSColor.white.withAlphaComponent(0.56).setStroke()
            plate.lineWidth = 0.8
            plate.stroke()
            icon("square.3.layers.3d", center: .init(x: 26, y: 22), color: .white, size: 13)
            text("\(stack) 项", rect: .init(x: 39, y: 14, width: 40, height: 18), size: 12, weight: .medium, color: .white)
        }
        NSGraphicsContext.restoreGraphicsState()
        rep.size = surface
        let result = NSImage(size: surface)
        result.addRepresentation(rep)
        return result
    }

    static func paint(_ card: Card, in r: CGRect, photo: NSImage?, lost: Bool, scale: Double, file: FilePreview?) {
        if card.kind.isAttachment {
            attachment(card, in: r, photo: photo, file: file, lost: lost, scale: scale)
            return
        }
        let radius: Double = card.kind.isText ? 14 : 19
        let shape = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let opaque = contrast || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let w = r.width, h = r.height
        let sc = min(scale, 1.5)
        let labelInk = NSColor.pair(0x172333, 0xF1F5F9)
        let subtleInk = NSColor.pair(0x485565, 0xC8D3DE)
        let labelPaper = NSColor.pair(0xFBFCFC, 0x232C38)
        let isPaper = card.kind.isText
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = CGSize(width: 0, height: -2)
        shadow.shadowBlurRadius = 4
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
        shadow.set()
        let alpha: CGFloat = opaque || isPaper ? 1 : 0.88
        (isPaper ? NSColor.pair(0xFFF2CF, 0x594529) : labelPaper).withAlphaComponent(alpha).setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        if isPaper {
            NSGradient(starting: NSColor.pair(0xFFEDB8, 0x57452E), ending: NSColor.pair(0xFFF5D6, 0x453722))?.draw(
                in: r, angle: 90)
        } else if !opaque {
            NSGradient(starting: .white.withAlphaComponent(0.13), ending: .clear)?.draw(in: r, angle: 45)
        }
        defer {
            NSGraphicsContext.restoreGraphicsState()
            (contrast ? NSColor.white : NSColor.white.withAlphaComponent(isPaper ? 0.44 : 0.60)).setStroke()
            shape.lineWidth = contrast ? 1.6 : 0.88
            shape.stroke()
        }

        switch card.kind {
        case .file, .image: break
        case .quote, .note:
            let inset: Double = w < 214 ? 16 : 24
            let tone = NSColor.pair(0x826031, 0xF1CF8F)
            icon(
                card.kind == .quote ? "quote.opening" : "pencil.line", center: .init(x: inset + 7, y: 27), color: tone,
                size: 16)
            let heading = card.kind == .note && !card.body.hasPrefix(card.title) ? card.title : card.kind.label
            text(
                heading, rect: .init(x: inset + 25, y: 18, width: max(48, w - 105), height: 20), size: 13, weight: .medium,
                color: tone)
            icon("ellipsis", center: .init(x: w - 25, y: 28), color: tone, size: 14)
            let count = card.body.prefix(73).count
            let fs = (count <= 25 ? (w < 250 ? 18.0 : 25.0) : count < 72 ? 18.0 : 15.0) * sc
            var body = String(card.body.prefix(1000))
            if count <= 18 && w >= 255 && !body.contains("\n"),
                let close = body.firstIndex(of: "」"), body.distance(from: body.startIndex, to: close) >= 3,
                body.distance(from: close, to: body.endIndex) > 3
            {
                body.insert("\n", at: body.index(after: close))
            }
            let short = count <= 30 && sc == 1
            let writing = CGRect(x: inset, y: 51, width: w - inset * 2, height: h - (short && h >= 176 ? 86 : 63))
            text(
                body, rect: writing, size: fs, weight: count <= 36 ? .medium : .regular, color: warm, wrap: true,
                serif: card.kind == .quote && fs >= 18)
            if short && h >= 176 {
                text(
                    card.host ?? card.created.relativeLabel,
                    rect: .init(x: inset, y: h - 30, width: w - 2 * inset, height: 22),
                    size: 12, color: tone)
            }
        case .link:
            let compact = w < 245
            let dial = compact ? 33.0 : 48.0
            let badge = CGRect(x: compact ? 12 : 18, y: (h - dial) / 2, width: dial, height: dial)
            let disk = NSBezierPath(ovalIn: badge)
            NSGradient(starting: NSColor(layer: 0x52C0FA), ending: NSColor(layer: 0x2651B5))?.draw(in: disk, angle: 63)
            NSColor.white.withAlphaComponent(0.56).setStroke()
            disk.lineWidth = 1
            disk.stroke()
            icon("safari", center: .init(x: badge.midX, y: badge.midY), color: .white, size: compact ? 19 : 29)
            let left = badge.maxX + (compact ? 9 : 15)
            let style = min(sc, 1.22)
            let domain = card.host ?? "网址"
            text(
                card.title, rect: .init(x: left, y: h / 2 - 24 * style, width: max(35, w - left - 44), height: 24 * style),
                size: (compact ? 14 : 16) * style, weight: .semibold, color: labelInk)
            let path = URL(string: card.body)?.path.removingPercentEncoding ?? ""
            let label = card.title == domain ? (path.count > 1 ? path : card.body) : domain
            text(
                label, rect: .init(x: left, y: h / 2 + 3, width: max(35, w - left - 44), height: 21 * style),
                size: (compact ? 11 : 13) * style, color: subtleInk, middle: true)
            icon("ellipsis", center: .init(x: w - 25, y: h / 2), color: subtleInk, size: 14)
        }
    }
}
