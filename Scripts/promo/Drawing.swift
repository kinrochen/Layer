// Shared drawing primitives. All coordinates are in a top-left, y-down 1080p design space.
import Accelerate
import CoreGraphics
import CoreText
import Foundation
import ImageIO

let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func ink(_ hex: Int, _ opacity: Double = 1) -> CGColor {
    CGColor(
        colorSpace: rgb,
        components: [
            Double(hex >> 16 & 255) / 255, Double(hex >> 8 & 255) / 255, Double(hex & 255) / 255, opacity
        ])!
}

func mix(_ x: Double, _ y: Double, _ u: Double) -> Double { x + (y - x) * u }
func unit(_ t: Double, _ a: Double, _ b: Double) -> Double { min(1, max(0, (t - a) / (b - a))) }
func ease(_ t: Double, _ a: Double, _ b: Double) -> Double {
    let u = unit(t, a, b)
    return u * u * (3 - 2 * u)
}
func ramp(_ t: Double, _ a: Double, _ b: Double) -> Double {
    let u = unit(t, a, b)
    return u * u * u * (10 - 15 * u + 6 * u * u)
}
func arrive(_ t: Double, _ a: Double, _ b: Double) -> Double {
    let u = unit(t, a, b)
    return 1 - pow(1 - u, 4)
}
func land(_ t: Double, _ a: Double, _ b: Double) -> Double {
    let u = unit(t, a, b)
    return 1 - (1 + 6.2 * u) * exp(-7 * u) * cos(4.6 * u)
}
func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect {
    CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)
}
func roundPath(_ rect: CGRect, _ radius: Double) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}
func bitmap(_ w: Int, _ h: Int) -> CGContext {
    let ctx = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: rgb,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: Double(h))
    ctx.scaleBy(x: 1, y: -1)
    ctx.setShouldSubpixelPositionFonts(true)
    ctx.setShouldSubpixelQuantizeFonts(false)
    ctx.interpolationQuality = .medium
    return ctx
}
func source(_ path: String) -> CGImage {
    let url = URL(fileURLWithPath: path) as CFURL
    guard let src = CGImageSourceCreateWithURL(url, nil),
        let image = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    else { fatalError("Missing artwork at \(path)") }
    return image
}

extension CGContext {
    func saved(_ paint: () -> Void) {
        saveGState()
        paint()
        restoreGState()
    }
    func local(_ x: Double, _ y: Double, _ scale: Double = 1, _ angle: Double = 0, _ paint: () -> Void) {
        saved {
            translateBy(x: x, y: y)
            if angle != 0 { rotate(by: angle) }
            scaleBy(x: scale, y: scale)
            paint()
        }
    }
    func layer(_ opacity: Double, _ paint: () -> Void) {
        if opacity <= 0 { return }
        if opacity >= 1 {
            paint()
            return
        }
        saved {
            setAlpha(opacity)
            beginTransparencyLayer(auxiliaryInfo: nil)
            paint()
            endTransparencyLayer()
        }
    }
    func fillPath(_ path: CGPath, _ color: CGColor) {
        addPath(path)
        setFillColor(color)
        fillPath()
    }
    func line(_ path: CGPath, _ color: CGColor, _ width: Double) {
        addPath(path)
        setStrokeColor(color)
        setLineWidth(width)
        strokePath()
    }
    func shadow(_ y: Double, _ blur: Double, _ alpha: Double = 0.33, _ hex: Int = 0x020c25) {
        let scale = hypot(ctm.a, ctm.b)
        setShadow(offset: CGSize(width: 0, height: -y * scale), blur: blur * scale, color: ink(hex, alpha))
    }
    func photo(_ image: CGImage, _ rect: CGRect, radius: Double = 0) {
        saved {
            if radius > 0 {
                addPath(roundPath(rect, radius))
                clip()
            }
            translateBy(x: rect.minX, y: rect.maxY)
            scaleBy(x: 1, y: -1)
            draw(image, in: CGRect(origin: .zero, size: rect.size))
        }
    }
    func fade(_ stops: [CGColor], _ start: CGPoint, _ end: CGPoint) {
        let g = CGGradient(colorsSpace: rgb, colors: stops as CFArray, locations: nil)!
        drawLinearGradient(g, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    func glow(_ x: Double, _ y: Double, _ radius: Double, _ color: Int, _ opacity: Double) {
        let stops = [ink(color, opacity), ink(color, opacity * 0.37), ink(color, 0)]
        let g = CGGradient(colorsSpace: rgb, colors: stops as CFArray, locations: nil)!
        drawRadialGradient(
            g, startCenter: point(x, y), startRadius: 0, endCenter: point(x, y), endRadius: radius, options: [])
    }

    // Visual centering, including mixed Han and Latin text.
    func label(
        _ text: String, _ x: Double, _ y: Double, _ size: Double, color: Int = 0xffffff,
        font: String = "PingFangSC-Semibold", tracking: Double = 0, align: Double = 0.5
    ) {
        let face = CTFontCreateWithName(font as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            .init(kCTFontAttributeName as String): face,
            .init(kCTForegroundColorAttributeName as String): ink(color),
            .init(kCTKernAttributeName as String): tracking
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        saved {
            translateBy(x: x - bounds.minX - bounds.width * align, y: y + bounds.midY)
            scaleBy(x: 1, y: -1)
            textMatrix = .identity
            textPosition = .zero
            CTLineDraw(line, self)
        }
    }
}

// Blur once at loading time. The moving camera shares these immutable plates.
func plate(_ image: CGImage, blur: UInt32) -> CGImage {
    let w = image.width, h = image.height
    let a = bitmap(w, h), b = bitmap(w, h)
    a.photo(image, CGRect(x: 0, y: 0, width: w, height: h))
    func buffer(_ c: CGContext) -> vImage_Buffer {
        vImage_Buffer(data: c.data, height: UInt(h), width: UInt(w), rowBytes: c.bytesPerRow)
    }
    var src = buffer(a), dst = buffer(b)
    for _ in 0..<3 {
        precondition(
            vImageBoxConvolve_ARGB8888(&src, &dst, nil, 0, 0, blur, blur, nil, vImage_Flags(kvImageEdgeExtend)) == 0)
        swap(&src, &dst)
    }
    return b.makeImage()!
}

struct Art {
    let tide = source("Resources/Tide.png")
    let glyphs: [String: CGImage] = {
        let dir = ".work/promo/mac"
        let names = (try! FileManager.default.contentsOfDirectory(atPath: dir)).filter { $0.hasSuffix(".png") }
        let map = Dictionary(uniqueKeysWithValues: names.map { (String($0.dropLast(4)), source(dir + "/" + $0)) })
        precondition(map["Finder"] != nil && map["Puzzle"] != nil, "Prepare desktop icons first")
        return map
    }()
    let tabs: CGImage
    let controls: CGImage
    let magnification: CGImage
    let icon = source("docs/Layer.png")
    let pdf = source("docs/screenshots/pdf.webp")
    let sheet: CGImage
    let tray = source("docs/screenshots/v135-batch.webp")
    let compass: CGImage
    let toolbar: CGImage
    let ridge: CGImage
    init() {
        sheet = pdf.cropping(to: CGRect(x: 420, y: 116, width: 820, height: 1161))!
        let board = source("docs/screenshots/board.webp")
        tabs = board.cropping(to: CGRect(x: 846, y: 54, width: 356, height: 47))!
        controls = board.cropping(to: CGRect(x: 1827, y: 55, width: 132, height: 45))!
        magnification = board.cropping(to: CGRect(x: 1840, y: 1005, width: 180, height: 55))!
        compass = board.cropping(to: CGRect(x: 1226, y: 517, width: 53, height: 53))!
        toolbar = board.cropping(to: CGRect(x: 836, y: 1004, width: 376, height: 56))!
        let mountains = source("Resources/Ridge.png")
        ridge = plate(mountains, blur: 3)
    }
}
