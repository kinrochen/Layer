import AppKit
import LayerCore
import UniformTypeIdentifiers

/// The same content-first frame for copied images and file references. Hit
/// testing, hover controls and painting all use this geometry in board points.
struct AttachmentFrame {
    let rect: CGRect
    let content: CGRect
    let compact: Bool
    let menu: CGPoint
    let radius: CGFloat
    init(_ rect: CGRect) {
        self.rect = rect
        compact = rect.height < 125
        let inset = BoardLayout.frameInset
        radius = compact ? min(16, rect.height * 0.42) : 19
        if compact {
            let width = max(1, min(rect.width * 0.32, rect.height - 12))
            content = CGRect(x: rect.minX + inset, y: rect.minY + inset, width: width, height: max(1, rect.height - 12))
        } else {
            content = CGRect(
                x: rect.minX + inset, y: rect.minY + inset, width: rect.width - 2 * inset,
                height: rect.height - BoardLayout.frameHeight)
        }
        menu = CGPoint(x: rect.maxX - 22, y: compact ? rect.midY : rect.maxY - BoardLayout.titleHeight / 2)
    }
}

extension CardPainter {
    private static let mainLabel = NSColor.pair(0x142034, 0xF6F9FF)
    private static let smallLabel = NSColor.pair(0x46576C, 0xD6E1EF)
    private static let pageInk = NSColor(layer: 0x182638)
    private static let pageDetail = NSColor(layer: 0x546377)

    static func attachment(
        _ card: Card, in rect: CGRect, photo: NSImage?, file: FilePreview?, lost: Bool, scale: Double
    ) {
        let frame = AttachmentFrame(rect)
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let solid = contrast || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let shape = NSBezierPath(roundedRect: rect, xRadius: frame.radius, yRadius: frame.radius)
        let bg = NSColor.pair(0xF8FBFF, 0x1F2A38)
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        if solid {
            bg.setFill()
            shape.fill()
        } else {
            NSGradient(
                starting: NSColor.pair(0xFFFFFF, 0x475768).withAlphaComponent(0.87),
                ending: bg.withAlphaComponent(0.83)
            )?.draw(in: rect, angle: 78)
        }
        let box = frame.content
        let radius = frame.radius - BoardLayout.frameInset
        let window = NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        window.addClip()
        let kind = card.kind == .image ? DocumentKind.photo : card.documentKind
        if lost {
            placeholder(card, in: box, missing: true)
        } else if card.isHTMLDocument, let file, file.heading != nil || file.image != nil || file.text?.isEmpty == false {
            webpage(file, in: box, compact: frame.compact, scale: scale)
        } else if let picture = photo ?? file?.image.map({ NSImage(cgImage: $0, size: .zero) }) {
            if kind == .pdf || kind == .quickLook {
                paperPreview(picture, in: box, compact: frame.compact)
            } else {
                mediaPreview(picture, in: box, opaque: solid)
            }
            if kind == .video {
                let disk = min(38, box.height * 0.52)
                let play = NSBezierPath(
                    ovalIn: CGRect(
                        x: box.midX - disk / 2, y: box.midY - disk / 2, width: disk, height: disk))
                NSColor.black.withAlphaComponent(0.40).setFill()
                play.fill()
                NSColor.white.withAlphaComponent(0.60).setStroke()
                play.lineWidth = 0.8
                play.stroke()
                icon("play.fill", center: CGPoint(x: box.midX + 1, y: box.midY), color: .white, size: disk * 0.43)
            }
        } else if let value = file?.text, !card.isHTMLDocument, !frame.compact {
            passage(value, kind: kind, in: box, scale: scale)
        } else {
            placeholder(card, in: box, missing: false)
        }
        NSGraphicsContext.restoreGraphicsState()
        NSColor.black.withAlphaComponent(contrast ? 0.45 : 0.10).setStroke()
        window.lineWidth = 0.7
        window.stroke()
        caption(card, frame: frame, preview: file, lost: lost, scale: min(scale, 1.35))
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if contrast {
            mainLabel.setStroke()
            shape.lineWidth = 1.5
            shape.stroke()
        } else {
            // Narrow specular rim, strongest at the leading top corner.
            let g = NSGraphicsContext.current!.cgContext
            g.addPath(shape.cgPath)
            g.setLineWidth(0.75)
            g.replacePathWithStrokedPath()
            g.clip()
            NSGradient(colors: [
                NSColor.white.withAlphaComponent(0.73), NSColor.white.withAlphaComponent(0.18),
                NSColor.white.withAlphaComponent(0.32)
            ])?.draw(in: rect.insetBy(dx: -1, dy: -1), angle: 63)
        }
    }

    private static func caption(_ card: Card, frame: AttachmentFrame, preview: FilePreview?, lost: Bool, scale: Double) {
        let r = frame.rect, mid = frame.menu.y
        let left = frame.compact ? frame.content.maxX + 12 : r.minX + 15
        let available = max(18, frame.menu.x - 19 - left)
        let referenced = card.kind == .file
        let font = min(14 * scale, available < 115 ? 14 : 19)
        let title = card.title.replacingOccurrences(of: "\n", with: " ")
        let color = lost ? warning : smallLabel
        let meta: String
        if let image = card.image {
            meta = "\(image.pixelWidth) × \(image.pixelHeight)"
        } else {
            meta = preview?.caption ?? ""
        }
        let status = lost ? (referenced ? "原件暂不可用" : "副本不可用") : (referenced ? "仅引用" : "")
        let symbol = lost ? "exclamationmark.triangle" : "link"
        let statusWidth: CGFloat = !status.isEmpty ? CGFloat(status.count) * 11.5 + 21 : 0
        let measured = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: font, weight: .medium)])
            .width
        let separate = !status.isEmpty && (available < statusWidth + min(measured, 94) + 12 || frame.compact)
        if separate && r.height >= 46 {
            let top = frame.compact ? (r.height > 72 ? 24.0 : 19.0) : 18.5
            text(
                title, rect: CGRect(x: left, y: mid - top, width: available, height: top + 4),
                size: min(font, top - 4.7), weight: .medium, color: mainLabel, middle: true)
            var description = status
            let extra = (preview?.heading ?? meta).replacingOccurrences(of: "\n", with: " ")
            if frame.compact && !lost && !extra.isEmpty && available > statusWidth + 50 {
                description += "  ·  " + extra
            }
            icon(symbol, center: .init(x: left + 6, y: mid + 10), color: color, size: 10)
            text(
                description, rect: .init(x: left + 17, y: mid + 3, width: max(1, available - 17), height: 18),
                size: available < 95 ? 10 : 11.5, weight: .regular, color: color)
        } else {
            let trailing = frame.menu.x - 19
            let infoWidth = ceil((meta as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11.5)]).width)
            let hasMeta = !lost && !meta.isEmpty && available - statusWidth - infoWidth > min(160, measured) + 42
            let detailWidth = (hasMeta ? infoWidth + 15 : 0) + statusWidth
            let titleWidth = max(20, available - (detailWidth > 0 ? detailWidth + 9 : 0))
            label(title, x: left, mid: mid, width: titleWidth, font: font, weight: .medium, color: mainLabel, middle: true)
            if hasMeta {
                label(meta, x: trailing - detailWidth, mid: mid, width: infoWidth + 2, font: 11.5, color: smallLabel)
            }
            if !status.isEmpty && r.height >= 46 {
                icon(symbol, center: .init(x: trailing - statusWidth + 6, y: mid), color: color, size: 11)
                label(
                    status, x: trailing - statusWidth + 17, mid: mid, width: statusWidth - 16,
                    font: 11.5, color: color)
            }
        }
        icon("ellipsis", center: frame.menu, color: smallLabel, size: 14)
    }
    private static func label(
        _ value: String, x: CGFloat, mid: CGFloat, width: CGFloat, font: CGFloat,
        weight: NSFont.Weight = .regular, color: NSColor, middle: Bool = false
    ) {
        let height = ceil(font * 1.26)
        text(
            value, rect: CGRect(x: x, y: (mid - height / 2).rounded(), width: width, height: height + 4),
            size: font, weight: weight, color: color, middle: middle)
    }
}

extension CardPainter {
    private static func drawImage(_ image: NSImage, rect: CGRect) {
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    /// Retain the entire image. Where a very long/panoramic source or an
    /// existing placement leaves gutters, diffuse the picture's own colours.
    private static func mediaPreview(_ image: NSImage, in box: CGRect, opaque: Bool) {
        let fit = fitRect(image.size, in: box)
        let mat = NSColor.pair(0xE4EAF0, 0x2B3543)
        mat.setFill()
        box.fill()
        let loose = box.width - fit.width > 3 || box.height - fit.height > 3
        if loose, !opaque, let original = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
            let swatch = CGContext(
                data: nil, width: 5, height: 5, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        {
            swatch.interpolationQuality = .high
            swatch.draw(original, in: CGRect(x: 0, y: 0, width: 5, height: 5))
            if let haze = swatch.makeImage() {
                drawImage(NSImage(cgImage: haze, size: NSSize(width: 5, height: 5)), rect: box)
                mat.withAlphaComponent(0.62).setFill()
                box.fill()
            }
        }
        NSGraphicsContext.saveGraphicsState()
        if loose {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
            shadow.shadowBlurRadius = 8
            shadow.shadowOffset = .init(width: 0, height: -1)
            shadow.set()
        }
        drawImage(image, rect: fit)
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func paperPreview(_ image: NSImage, in box: CGRect, compact: Bool) {
        let fit = fitRect(image.size, in: box)
        guard !compact, fit.width < box.width * 0.78, box.width >= 172 else {
            mediaPreview(image, in: box, opaque: true)
            return
        }
        NSGradient(starting: NSColor.pair(0xE3EAF1, 0x425062), ending: NSColor.pair(0xC5CFDC, 0x273446))?
            .draw(in: box, angle: 94)
        let width = min(box.width - 24, box.width * 0.76)
        let height = width * image.size.height / max(1, image.size.width)
        let page = CGRect(x: box.midX - width / 2, y: box.minY + 14, width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.24)
        shadow.shadowBlurRadius = 10
        shadow.shadowOffset = CGSize(width: 0, height: -3)
        shadow.set()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: page, xRadius: 3, yRadius: 3).fill()
        NSGraphicsContext.restoreGraphicsState()
        NSBezierPath(roundedRect: page, xRadius: 3, yRadius: 3).addClip()
        drawImage(image, rect: page)
    }

    private static func webpage(_ file: FilePreview, in box: CGRect, compact: Bool, scale: Double) {
        NSColor(layer: 0xFCFCFB).setFill()
        box.fill()
        let compactArt = compact || box.width < 164
        let sc = min(scale, 1.24)
        let margin = min(23, max(12, box.width * 0.059))
        let contentWidth = box.width - 2 * margin
        var y = box.minY + margin
        if let image = file.image {
            let showBody = file.subtitle == nil || box.height > 216 * sc
            let reserve = (showBody ? 123.0 : 80.0) * sc
            let depth = compactArt ? box.height : min(box.height * 0.62, max(box.height * 0.37, box.height - reserve))
            let strip = CGRect(x: box.minX, y: box.minY, width: box.width, height: depth)
            let s = max(strip.width / CGFloat(image.width), strip.height / CGFloat(image.height))
            let w = CGFloat(image.width) * s, h = CGFloat(image.height) * s
            NSGraphicsContext.saveGraphicsState()
            strip.clip()
            drawImage(
                NSImage(cgImage: image, size: .zero),
                rect: CGRect(
                    x: strip.midX - w / 2, y: strip.midY - h / 2, width: w, height: h))
            NSGraphicsContext.restoreGraphicsState()
            if compactArt { return }
            y = strip.maxY + min(15, margin * 0.7)
        }
        if compact {
            icon(
                "safari", center: .init(x: box.midX, y: box.midY), color: NSColor(layer: 0x2767BA),
                size: min(28, box.width * 0.6))
            return
        }
        let x = box.minX + margin
        if let heading = file.heading {
            let size = max(16, min(27, box.width * 0.078)) * sc
            let rows: CGFloat = file.image == nil && file.subtitle == nil && box.height > 164 ? 2 : 1
            let headingFont = NSFont.systemFont(ofSize: size, weight: .bold)
            let needsWrap = (heading as NSString).size(withAttributes: [.font: headingFont]).width > contentWidth
            let height = ceil(size * (needsWrap && rows > 1 ? 2.74 : 1.3))
            text(
                heading, rect: CGRect(x: x, y: y, width: contentWidth, height: height),
                size: size, weight: .bold, color: pageInk, wrap: needsWrap && rows > 1)
            y += height + 2
        }
        if let subtitle = file.subtitle, box.maxY - y >= 17 * sc {
            let size = min(17, max(13, box.width * 0.049)) * sc
            text(
                subtitle, rect: CGRect(x: x, y: y, width: contentWidth, height: 1.4 * size),
                size: size, weight: .medium, color: pageInk)
            y += size * 1.42 + 5
        }
        if let body = file.text, !body.isEmpty, box.maxY - y >= 25 * sc {
            text(
                body, rect: CGRect(x: x, y: y, width: contentWidth, height: box.maxY - y - 9),
                size: (box.width > 280 ? 13 : 12) * sc, color: pageDetail, wrap: true)
        }
    }

    private static func passage(_ value: String, kind: DocumentKind, in box: CGRect, scale: Double) {
        let code = kind == .code
        NSColor(layer: code ? 0x182331 : 0xFCFCFA).setFill()
        box.fill()
        let area = box.insetBy(dx: min(21, box.width * 0.067), dy: 15)
        var body = value.isEmpty ? "空白文件" : value
        var top = area.minY
        let sc = min(1.35, scale)
        if kind == .markdown, let lead = body.split(separator: "\n", maxSplits: 1).first, lead.first == "#" {
            let heading = String(lead.drop(while: { $0 == "#" || $0 == " " }))
            text(
                heading, rect: CGRect(x: area.minX, y: top, width: area.width, height: 26 * sc),
                size: 18 * sc, weight: .semibold, color: pageInk)
            top += 30 * sc
            body = String(body.dropFirst(lead.count)).stripped
        }
        let remaining = CGRect(x: area.minX, y: top, width: area.width, height: max(0, area.maxY - top))
        if remaining.height >= 16 {
            text(
                body, rect: remaining, size: (code ? 12 : 14) * sc,
                color: code ? NSColor(layer: 0xD9E5F2) : pageInk, wrap: true, mono: code)
        }
    }

    private static func placeholder(_ card: Card, in box: CGRect, missing: Bool) {
        NSColor.pair(0xE7ECF2, 0x364455).setFill()
        box.fill()
        let midpoint = CGPoint(x: box.midX, y: box.midY)
        if missing {
            icon("exclamationmark.triangle", center: midpoint, color: warning, size: min(25, box.height * 0.52))
        } else if card.kind == .image || card.documentKind == .photo {
            icon("photo", center: midpoint, color: smallLabel, size: min(25, box.height * 0.52))
        } else if card.documentKind == .audio {
            icon("waveform", center: midpoint, color: smallLabel, size: min(37, box.height * 0.51))
        } else if card.isHTMLDocument {
            icon("safari", center: midpoint, color: smallLabel, size: min(34, box.height * 0.53))
        } else {
            let type = UTType(filenameExtension: (card.filename as NSString).pathExtension) ?? .data
            let image = NSWorkspace.shared.icon(for: type)
            let side = min(94, min(box.width, box.height) - 6)
            let area = CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side)
            drawImage(image, rect: fitRect(image.size, in: area))
        }
    }
}
