import CoreGraphics
import CoreText
import Foundation

// Geometry and layers follow Sources/Layer/Canvas/FolderObject.swift at 270 pt wide.
// The origin is centered horizontally at the top of the fully seated papers.
func drawFolder(_ c: CGContext, style: Int, photo: CGImage, inserted: Double) {
    let progress = max(0, min(1, inserted))
    let scale = hypot(c.ctm.a, c.ctm.b)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    func color(_ rgb: Int, _ alpha: Double = 1) -> CGColor {
        CGColor(
            colorSpace: space,
            components: [
                Double((rgb >> 16) & 255) / 255, Double((rgb >> 8) & 255) / 255, Double(rgb & 255) / 255, alpha
            ])!
    }
    func gradient(_ colors: [CGColor], _ start: CGPoint, _ end: CGPoint) {
        let ramp = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
        c.drawLinearGradient(ramp, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    func light(_ x: Double, _ y: Double, _ radius: Double, _ rgb: Int, _ alpha: Double) {
        let ramp = CGGradient(colorsSpace: space, colors: [color(rgb, alpha), color(rgb, 0)] as CFArray, locations: nil)!
        let center = CGPoint(x: x, y: y)
        c.drawRadialGradient(ramp, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }
    func cast(_ path: CGPath, _ fill: CGColor, _ rise: Double, _ blur: Double, _ alpha: Double) {
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -rise * scale), blur: blur * scale, color: color(0x061023, alpha))
        c.addPath(path)
        c.setFillColor(fill)
        c.fillPath()
        c.restoreGState()
    }
    func type(_ text: String, _ size: Double, _ x: Double, _ y: Double, _ rgb: Int, _ face: String = "HelveticaNeue-Bold") {
        let line = NSAttributedString(
            string: text,
            attributes: [
                .init(kCTFontAttributeName as String): CTFontCreateWithName(face as CFString, size, nil),
                .init(kCTForegroundColorAttributeName as String): color(rgb)
            ])
        let matrix = c.textMatrix, position = c.textPosition
        c.saveGState()
        c.translateBy(x: x, y: y)
        c.scaleBy(x: 1, y: -1)
        c.textMatrix = .identity
        c.textPosition = .zero
        CTLineDraw(CTLineCreateWithAttributedString(line), c)
        c.restoreGState()
        c.textMatrix = matrix
        c.textPosition = position
    }
    c.saveGState()
    c.beginTransparencyLayer(in: CGRect(x: -218, y: -182, width: 436, height: 475), auxiliaryInfo: nil)
    let back = CGMutablePath()
    back.move(to: CGPoint(x: -129, y: 81))
    back.addQuadCurve(to: CGPoint(x: -108, y: 56), control: CGPoint(x: -129, y: 56))
    back.addLine(to: CGPoint(x: -45, y: 56))
    back.addCurve(to: CGPoint(x: -3, y: 76), control1: CGPoint(x: -23, y: 56), control2: CGPoint(x: -26, y: 76))
    back.addLine(to: CGPoint(x: 108, y: 76))
    back.addQuadCurve(to: CGPoint(x: 129, y: 99), control: CGPoint(x: 129, y: 76))
    back.addLine(to: CGPoint(x: 129, y: 205))
    back.addQuadCurve(to: CGPoint(x: 108, y: 229), control: CGPoint(x: 129, y: 229))
    back.addLine(to: CGPoint(x: -108, y: 229))
    back.addQuadCurve(to: CGPoint(x: -129, y: 205), control: CGPoint(x: -129, y: 229))
    back.closeSubpath()
    cast(
        CGPath(ellipseIn: CGRect(x: -127, y: 218, width: 254, height: 18), transform: nil), color(0x041423, 0.55), 3, 17,
        0.8)
    cast(back, color(0x66B2EF, 0.8), 7, 23, 0.32)
    c.saveGState()
    c.addPath(back)
    c.clip()
    gradient(
        [color(0xA1DEFD, 0.68), color(0x1C5586, 0.77), color(0x55ABF2, 0.68)], CGPoint(x: -70, y: 50),
        CGPoint(x: 35, y: 204))
    c.setStrokeColor(color(0xFCFFFF, 0.6))
    c.setLineWidth(2.3)
    c.addPath(back)
    c.strokePath()
    c.restoreGState()

    // Each paper is composited separately, so its texture and shadow fade in together.
    func paper(_ cover: Bool) {
        let t = min(1, max(0, cover ? (progress - 0.08) / 0.92 : progress / 0.88))
        if t <= 0 { return }
        let width = cover ? 202.0 : 173.0
        let lift = 1 - t
        c.saveGState()
        c.translateBy(x: cover ? -18 - lift * 21 : 33 + lift * 18, y: (cover ? 98 : 82) - lift * 119)
        c.rotate(by: (cover ? -5 - lift * 9 : 9 + lift * 10) * .pi / 180)
        c.translateBy(x: -width / 2, y: -70.5)
        c.setAlpha(min(1, t * 2.2))
        c.beginTransparencyLayer(in: CGRect(x: -48, y: -48, width: width + 96, height: 251), auxiliaryInfo: nil)
        let page = CGPath(
            roundedRect: CGRect(x: 0, y: 0, width: width, height: 141), cornerWidth: 9, cornerHeight: 9, transform: nil)
        cast(page, color(0xFCFAF7), 4, 21, 0.42)
        c.addPath(page)
        c.clip()
        if !cover && style != 0 {
            gradient([color(0xFFE9B9), color(0xF9D891)], .zero, CGPoint(x: 89, y: 142))
            c.setFillColor(color(0x483D2A))
            for i in 0..<3 {
                c.fill(CGRect(x: 15, y: Double(16 + 3 * i), width: i == 2 ? 8 : 13, height: 1.3))
            }
            type(style == 1 ? "把「今晚场次」放到" : "天黑以后，找一盏灯", 14.5, 15, 45, 0x483D2A, "PingFangSC-Medium")
            type(style == 1 ? "首屏。" : "做参照。", 14.5, 15, 66, 0x483D2A, "PingFangSC-Medium")
            c.setLineWidth(1.8)
            c.setStrokeColor(color(0xFFFFFF, 0.81))
            c.addPath(page)
            c.strokePath()
        } else {
            let inside = CGRect(x: 5, y: 5, width: width - 10, height: style == 0 ? 131 : 123)
            c.addPath(CGPath(roundedRect: inside, cornerWidth: 5, cornerHeight: 5, transform: nil))
            c.clip()
            if style == 0 {
                c.setFillColor(color(cover ? 0xFFFFFF : 0x272A2E))
                c.fill(inside)
                if cover {
                    type("HARBOR LIGHT", 20, 8, 69, 0x090B0D)
                } else {
                    type("# Harbor Light", 12, 16, 31, 0xFAFAFA, "Menlo-Bold")
                }
            } else {
                c.translateBy(x: width / 2, y: inside.maxY)
                c.scaleBy(x: 1, y: -1)
                let w = inside.height * Double(photo.width) / Double(photo.height)
                c.interpolationQuality = .high
                c.draw(photo, in: CGRect(x: -w / 2, y: 0, width: w, height: inside.height))
            }
        }
        c.endTransparencyLayer()
        c.restoreGState()
    }
    paper(false)
    paper(true)

    let pocket = CGPath(
        roundedRect: CGRect(x: -135, y: 142, width: 270, height: 87.5), cornerWidth: 22, cornerHeight: 22, transform: nil)
    cast(pocket, color(0x589CDA, 0.36), 2, 13, 0.36)
    c.addPath(pocket)
    c.clip()
    let top = CGPoint(x: 0, y: 142), base = CGPoint(x: 0, y: 230)
    gradient([color(0xDCF3FF, 0.32), color(0x6BB8F9, 0.52), color(0x255C90, 0.65)], top, base)
    light(-90, 220, 143, 0x061B30, 0.63)
    light(-74 + 143 * progress, 123, 120, 0xDFF7FF, 0.21)
    gradient([color(0x16355C, 0), color(0x0A2848, 0.14)], CGPoint(x: 0, y: 184), base)
    c.saveGState()
    c.addPath(pocket.copy(strokingWithWidth: 2.55, lineCap: .round, lineJoin: .round, miterLimit: 1))
    c.clip()
    gradient([color(0xFFFFFF, 0.95), color(0xFAFFFF, 0.23), color(0xFAFFFF, 0.53)], top, base)
    c.restoreGState()

    if progress > 0 {
        c.setAlpha(min(1, progress * 1.6))
        c.setFillColor(color(0xFFFFFF))
        c.setStrokeColor(color(0xFFFFFF))
        c.setLineWidth(1.6)
        c.setLineJoin(.round)
        c.setLineCap(.round)
        c.setShadow(offset: CGSize(width: 0, height: -scale), blur: 4 * scale, color: color(0x041321, 0.38))
        if style == 1 {
            c.fillEllipse(in: CGRect(x: -117, y: 195, width: 16, height: 16))
            c.setStrokeColor(color(0x204667))
            c.move(to: CGPoint(x: -112.5, y: 203))
            c.addLine(to: CGPoint(x: -110, y: 206))
            c.addLine(to: CGPoint(x: -105.5, y: 199.5))
        } else {
            c.move(to: CGPoint(x: -116, y: 198))
            c.addLine(to: CGPoint(x: -109, y: 194))
            c.addLine(to: CGPoint(x: -102, y: 198))
            c.addLine(to: CGPoint(x: -109, y: 202))
            c.closePath()
            for y in [200, 204] {
                c.move(to: CGPoint(x: -113, y: y))
                c.addLine(to: CGPoint(x: -116, y: y + 2))
                c.addLine(to: CGPoint(x: -109, y: y + 6))
                c.addLine(to: CGPoint(x: -102, y: y + 2))
                c.addLine(to: CGPoint(x: -105, y: y))
            }
        }
        c.strokePath()
        type(["7", "4", "5"][style], 16, -94, 208.5, 0xFFFFFF)
    }
    c.endTransparencyLayer()
    c.restoreGState()
}
