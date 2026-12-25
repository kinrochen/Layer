import CoreGraphics
// Build-time artwork. Coordinates are in a top-left origin design space.
import Foundation
import ImageIO
import UniformTypeIdentifiers

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let galleryOnly = CommandLine.arguments.contains("--gallery")
var palette: [Int: Int] = [:]
func color(_ pigment: Int, _ alpha: CGFloat = 1) -> CGColor {
    let rgb = palette[pigment] ?? pigment
    return CGColor(
        colorSpace: colorSpace,
        components: [
            CGFloat((rgb >> 16) & 255) / 255, CGFloat((rgb >> 8) & 255) / 255,
            CGFloat(rgb & 255) / 255, alpha
        ])!
}
func render(_ name: String, w: Int, h: Int, scale: Double = 1, _ drawing: (CGContext) -> Void) {
    let width = Int(Double(w) * scale), height = Int(Double(h) * scale)
    let ctx = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(height))
    ctx.scaleBy(x: scale, y: -scale)
    drawing(ctx)
    let dest = CGImageDestinationCreateWithURL(
        output.appendingPathComponent(name) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(dest))
}
func fade(_ c: CGContext, _ stops: [(Int, Double)], from: CGPoint, to: CGPoint) {
    let colors = stops.map { color($0.0) } as CFArray
    let locations: [CGFloat] = stops.map { CGFloat($0.1) }
    let g = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations)!
    c.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}
func polygon(_ p: [(Double, Double)]) -> CGPath {
    let path = CGMutablePath()
    path.addLines(between: p.map { CGPoint(x: $0.0, y: $0.1) })
    path.closeSubpath()
    return path
}
func fill(_ c: CGContext, _ path: CGPath, _ rgb: Int, _ alpha: Double = 1) {
    c.addPath(path)
    c.setFillColor(color(rgb, alpha))
    c.fillPath()
}
func stroke(_ c: CGContext, _ p: CGPath, _ rgb: Int, _ width: Double, _ alpha: Double = 1) {
    c.addPath(p)
    c.setStrokeColor(color(rgb, alpha))
    c.setLineWidth(width)
    c.strokePath()
}
func gradientPath(_ c: CGContext, _ p: CGPath, _ a: Int, _ b: Int) {
    let bounds = p.boundingBoxOfPath
    c.saveGState()
    c.addPath(p)
    c.clip()
    fade(c, [(a, 0), (b, 1)], from: CGPoint(x: bounds.midX, y: bounds.minY), to: CGPoint(x: bounds.midX, y: bounds.maxY))
    c.restoreGState()
}

// Two overlapping panes, with the rear pane diffused through the frosted front.
func icon(_ c: CGContext) {
    let scale = CGFloat(c.width) / 1024
    let small = c.width <= 32
    let tile = CGMutablePath()
    tile.move(to: CGPoint(x: 512, y: 100))
    for corner in 0..<4 {
        let turn = CGAffineTransform(translationX: 512, y: 512).rotated(by: .pi / 2 * CGFloat(corner))
            .translatedBy(x: -512, y: -512)
        tile.addLine(to: CGPoint(x: 610, y: 100).applying(turn))
        tile.addCurve(
            to: CGPoint(x: 859, y: 165).applying(turn),
            control1: CGPoint(x: 743, y: 100).applying(turn), control2: CGPoint(x: 810, y: 116).applying(turn))
        tile.addCurve(
            to: CGPoint(x: 924, y: 414).applying(turn),
            control1: CGPoint(x: 908, y: 214).applying(turn), control2: CGPoint(x: 924, y: 281).applying(turn))
        tile.addLine(to: CGPoint(x: 924, y: 512).applying(turn))
    }
    tile.closeSubpath()
    func light(_ x: Double, _ y: Double, _ radius: Double, _ rgb: Int, _ intensity: Double) {
        let origin = CGPoint(x: x, y: y)
        let g = CGGradient(
            colorsSpace: colorSpace, colors: [color(rgb, intensity), color(rgb, 0)] as CFArray, locations: nil)!
        c.drawRadialGradient(g, startCenter: origin, startRadius: 0, endCenter: origin, endRadius: radius, options: [])
    }
    func inside(_ p: CGPath, _ painting: () -> Void) {
        c.saveGState()
        c.addPath(p)
        c.clip()
        painting()
        c.restoreGState()
    }
    func shade(_ p: CGPath, _ offset: Double, _ radius: Double, _ rgb: Int, _ opacity: Double) {
        c.saveGState()
        // Cast only the shadow so the material underneath remains visible.
        c.translateBy(x: -1500, y: 0)
        c.setShadow(
            offset: CGSize(width: 1500 * scale, height: -offset * scale), blur: radius * scale,
            color: color(rgb, small ? 0.48 * opacity : opacity))
        fill(c, p, 0)
        c.restoreGState()
    }
    func rim(_ p: CGPath, _ width: Double, _ stops: [(Int, Double)], _ alpha: Double = 1) {
        let outline = p.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1)
        inside(outline) {
            c.setAlpha(alpha)
            let b = p.boundingBoxOfPath
            fade(c, stops, from: CGPoint(x: b.minX, y: b.minY), to: CGPoint(x: b.maxX, y: b.maxY))
        }
    }
    func panel(_ x: Double) -> CGPath {
        let w = 357.0, h = 442.0, slope = -0.47, r = 79.0, y = 287.0
        var skew = CGAffineTransform(a: 1, b: slope, c: 0, d: 1, tx: x, ty: y - w * slope / 2)
        return CGPath(
            roundedRect: CGRect(x: 0, y: 0, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: &skew)
    }
    func edge(_ p: CGPath) {
        guard !small else { return }
        inside(p) {
            stroke(c, p, 0xFFFFFF, 21, 0.15)
            stroke(c, p, 0xEDF6FF, 10, 0.25)
        }
        rim(
            p, 4, [(0xFFFFFF, 0), (0xFAFDFF, 0.25), (0xBDDBFF, 0.4), (0xFFFFFF, 0.61), (0x92BAFF, 0.8), (0xFFFFFF, 1)], 0.92
        )
    }
    shade(tile, 15, 27, 0x152650, 0.27)
    inside(tile) {
        fade(
            c, [(0xFFFFFF, 0), (0xF5F7FC, 0.4), (0xDFE5F1, 0.9), (0xCBD1E2, 1)],
            from: CGPoint(x: 520, y: 112), to: CGPoint(x: 502, y: 950))
        light(845, 640, 366, 0xFFFFFF, 0.61)
        light(300, 849, 312, 0xFFFFFF, 0.67)
        if !small { stroke(c, tile, 0x121E39, 19, 0.045) }
    }
    rim(tile, 5, [(0xFFFFFF, 0), (0xA4AED0, 0.41), (0xFFFFFF, 0.6), (0x9FA9CA, 1)], 0.65)
    let back = panel(210)
    let front = panel(455)
    shade(back, 31, 56, 0x0B2367, 0.31)
    shade(back, 8, 11, 0x0D1B65, 0.28)
    inside(back) {
        fade(
            c, [(0x78CDFF, 0), (0x1F7CFF, 0.34), (0x233FE3, 0.66), (0x19098C, 0.94)],
            from: CGPoint(x: 287, y: 182), to: CGPoint(x: 426, y: 781))
        light(389, 320, 227, 0x4BC0FF, 0.86)
        light(597, 243, 200, 0x796CFF, 0.99)
        light(193, 689, 255, 0x703DFF, 0.57)
        light(188, 396, 233, 0xD5F2FF, 0.41)
        stroke(c, back, 0xE7F8FF, 28, 0.1)
    }
    edge(back)
    shade(front, 21, 32, 0x131A5E, 0.25)
    shade(front, 55, 77, 0x263789, 0.24)
    inside(front) {
        fade(
            c, [(0xF7FBFF, 0), (0xB8D8FF, 0.29), (0x8CAFFF, 0.56), (0x5046D8, 0.91)],
            from: CGPoint(x: 541, y: 206), to: CGPoint(x: 705, y: 742))
        light(717, 288, 199, 0xFFFFFF, 0.77)
        light(849, 520, 230, 0x978DFF, 0.88)
        shade(back, 1, 63, 0x1730CD, 0.76)
        light(528, 598, 205, 0x182FBF, 0.37)
        light(600, 395, 277, 0x81B8FF, 0.31)
        light(824, 443, 222, 0xB5C9FF, 0.55)
        light(616, 778, 151, 0x9280FF, 0.59)
        light(424, 349, 251, 0xFFFFFF, 0.56)
        light(753, 688, 202, 0xDCEAFF, 0.4)
        light(502, 791, 165, 0xB4DEFF, 0.69)
        light(514, 753, 93, 0xF2F3FF, 0.46)
        light(819, 628, 137, 0xDEE7FF, 0.64)
        stroke(c, front, 0xECF7FF, 27, 0.09)
    }
    edge(front)
    rim(
        front, small ? 21 : 6,
        [(0xFFFFFF, 0.10), (0xDEECFF, 0.25), (0x98B7FA, 0.46), (0xE6F6FF, 0.55), (0xBACAFF, 0.83), (0xFFFFFF, 1)], 0.72)
}

if !galleryOnly {
    try FileManager.default.createDirectory(
        at: output.appendingPathComponent("Layer.iconset"), withIntermediateDirectories: true)
    for dimension in [16, 32, 128, 256, 512] {
        for multiplier in 1...2 {
            render(
                "Layer.iconset/icon_\(dimension)x\(dimension)\(multiplier == 2 ? "@2x" : "").png",
                w: 1024, h: 1024, scale: Double(dimension * multiplier) / 1024, icon)
        }
    }
}

struct Noise {
    private var seed: UInt64 = 268572
    mutating func random(_ magnitude: Double = 1) -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(seed >> 11) / 9007199254740992.0 * magnitude
    }
}
func tide(_ c: CGContext) {
    var rng = Noise()
    let w = 1600.0, h = 960.0, line = 572.0
    func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ rgb: Int, _ opacity: Double = 1) {
        c.setFillColor(color(rgb, opacity))
        c.fill(CGRect(x: x, y: y, width: width, height: height))
    }
    func dot(_ x: Double, _ y: Double, _ r: Double, _ rgb: Int, _ opacity: Double = 1) {
        c.setFillColor(color(rgb, opacity))
        c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }
    func glow(_ x: Double, _ y: Double, _ r: Double, _ rgb: Int, _ opacity: Double) {
        let center = CGPoint(x: x, y: y)
        let g = CGGradient(
            colorsSpace: colorSpace, colors: [color(rgb, opacity), color(rgb, 0)] as CFArray, locations: [0, 1])!
        c.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: r, options: [])
    }
    func ridge(_ points: [(Double, Double)], floor: Double, rgb: Int, detail: Double, left: Bool = false) {
        var coords = [(Double, Double)]()
        for (a, b) in zip(points, points.dropFirst()) {
            let count = max(1, Int(abs(a.0 - b.0) / 2))
            var noise = 0.0
            for i in 0..<count {
                let u = Double(i) / Double(count)
                noise = noise * 0.83 + (rng.random(2) - 1) * detail
                let y = a.1 + (b.1 - a.1) * u + noise + sin((a.0 + (b.0 - a.0) * u) / 10.0) * detail
                coords.append((a.0 + (b.0 - a.0) * u, min(floor, y)))
            }
        }
        coords += [points.last!, (points.last!.0, floor), (points.first!.0, floor)]
        fill(c, polygon(coords), rgb)
    }
    fade(
        c, [(0x213C70, 0), (0x667DAA, 0.22), (0xD8959E, 0.52), (0xFFB48A, 0.76), (0xFFE2AB, 1)],
        from: .zero, to: CGPoint(x: 0, y: line))
    glow(958, 362, 580, 0xFFB576, 0.66)
    for _ in 0..<144 {
        dot(rng.random(w), rng.random(234), 0.4 + rng.random(1), 0xFFFBE1, rng.random(0.7))
    }
    for _ in 0..<42 {
        let x = rng.random(w), y = 230 + rng.random(210), length = 24 + rng.random(380)
        fill(
            c, polygon([(x, y), (x + length * 0.4, y - rng.random(7)), (x + length, y - 2), (x + length * 0.55, y + 3)]),
            0xFFE3BA, rng.random(0.15))
    }
    glow(950, 365, 222, 0xFFEAB1, 0.52)
    dot(950, 365, 68, 0xFFF1BE)
    c.saveGState()
    c.clip(to: CGRect(x: 0, y: line, width: w, height: h - line))
    fade(
        c, [(0xF5AF90, 0), (0x9C829B, 0.26), (0x476394, 0.66), (0x203D71, 1)],
        from: CGPoint(x: 0, y: line), to: CGPoint(x: 0, y: h))
    c.restoreGState()
    for _ in 0..<2600 {
        let x = rng.random(w), y = line + rng.random(h - line)
        let d = (y - line) / (h - line)
        let light = rng.random() < 0.57
        rect(x, y, 2 + rng.random(36) * (0.5 + d), 0.6 + rng.random(1.55), light ? 0xFFDEC0 : 0x203960, rng.random(0.21))
    }
    for _ in 0..<310 {
        let d = rng.random()
        let x = 950 + (rng.random() - rng.random()) * (58 + d * 210)
        let y = line + d * 364
        rect(x, y, rng.random(52) + 2, 0.9 + rng.random(2), 0xFFF5CB, (1 - d) * rng.random(0.96))
    }
    ridge(
        [
            (0, 331), (220, 378), (430, 354), (577, 416), (696, 391), (814, 469), (872, 450), (966, 510), (1055, 481),
            (1102, 502), (1232, 397), (1310, 421), (1445, 351), (1600, 366)
        ], floor: line, rgb: 0xCA8292, detail: 2)
    ridge(
        [
            (0, 286), (96, 326), (188, 388), (340, 344), (511, 433), (588, 418), (726, 508), (802, 496), (906, 561),
            (1014, 573)
        ], floor: line, rgb: 0x94658A, detail: 2.2)
    ridge(
        [(883, line), (1006, 536), (1148, 449), (1248, 465), (1416, 370), (1484, 397), (1600, 308)], floor: line,
        rgb: 0x95678C, detail: 2.7)
    ridge(
        [(0, 352), (101, 380), (262, 487), (312, 450), (462, 510), (556, 490), (679, 556), (729, 573)], floor: line + 3,
        rgb: 0x634F7E, detail: 2.8)
    ridge(
        [(1078, 576), (1164, 545), (1238, 494), (1279, 514), (1441, 441), (1505, 443), (1600, 393)], floor: line + 9,
        rgb: 0x60527F, detail: 2)
    ridge(
        [(0, 421), (102, 485), (157, 470), (252, 538), (356, 558), (468, 595), (555, 611)], floor: 618, rgb: 0x393D67,
        detail: 2.6)
    ridge(
        [(1153, 632), (1250, 599), (1326, 548), (1396, 568), (1519, 491), (1600, 419)], floor: 634, rgb: 0x38416B, detail: 3
    )
    ridge([(1342, 684), (1434, 632), (1490, 628), (1600, 534)], floor: 687, rgb: 0x222F53, detail: 2.2)
    for _ in 0..<72 {
        let x = 14 + rng.random(282)
        dot(x, 574 + x * 0.14 + rng.random(24), 0.9 + rng.random(1.9), 0xFFD696, 0.68)
    }
    ridge(
        [(0, 536), (132, 569), (199, 615), (286, 626), (322, 603), (425, 612), (466, 634), (544, 655)], floor: 658,
        rgb: 0x172544, detail: 2)
    // Lantern, keeper's house and reflected light.
    rect(325, 587, 61, 31, 0x253254)
    fill(c, polygon([(316, 588), (345, 566), (364, 566), (391, 589)]), 0x202943)
    rect(350, 593, 7, 10, 0xFFE3A2)
    fill(c, polygon([(395, 612), (405, 503), (421, 503), (432, 616)]), 0xFFE4BC)
    fill(c, polygon([(395, 612), (405, 503), (413, 503), (414, 615)]), 0xB78B8C)
    fill(c, polygon([(401, 549), (403, 530), (424, 530), (426, 549)]), 0xBB564C)
    rect(398, 497, 31, 9, 0x21263F)
    rect(402, 478, 23, 20, 0x3C3757)
    rect(405, 480, 17, 15, 0xFFF2AC)
    rect(412, 458, 2, 16, 0x21263F)
    fill(c, polygon([(395, 479), (413, 464), (431, 479)]), 0x222A48)
    glow(414, 489, 47, 0xFFBC64, 0.83)
    dot(414, 488, 4, 0xFFF8C1)
    for _ in 0..<34 { rect(406 + rng.random(14), 660 + rng.random(94), rng.random(18), 1.8, 0xFFCD83, rng.random(0.73)) }
    // A late boat.
    let boat = 1092.0
    rect(boat, 642, 2.5, 92, 0x32314C)
    fill(c, polygon([(boat - 4, 650), (boat - 4, 721), (boat - 31, 721)]), 0xFFF1CA)
    fill(c, polygon([(boat + 7, 666), (boat + 7, 721), (boat + 29, 721)]), 0xE9BBA6)
    fill(c, polygon([(boat - 40, 727), (boat + 42, 727), (boat + 28, 740), (boat - 29, 740)]), 0x1D2C4E)
    for _ in 0..<40 {
        rect(boat - 28 + rng.random(48), 742 + rng.random(45), rng.random(18), 1.8, 0x26345A, rng.random(0.78))
    }
    for (x, y, s) in [
        (694.0, 276.0, 1.0), (740, 259, 0.8), (783, 271, 0.62), (1186, 341, 0.58), (1210, 331, 0.38), (1170, 328, 0.35)
    ] {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: x - 19 * s, y: y - 5 * s))
        p.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: x - 5 * s, y: y - 7 * s))
        p.addQuadCurve(to: CGPoint(x: x + 17 * s, y: y - 12 * s), control: CGPoint(x: x + 6 * s, y: y - 10 * s))
        stroke(c, p, 0x242D50, 3.4 * s, 0.87)
    }
    ridge(
        [(0, 624), (78, 679), (145, 716), (208, 709), (306, 789), (389, 817), (465, 876), (534, 909), (705, 961)],
        floor: h + 5, rgb: 0x1B2B50, detail: 3.6)
    ridge([(0, 738), (110, 752), (189, 841), (301, 856), (373, 894), (468, 960)], floor: h + 5, rgb: 0x0D1C3C, detail: 4.1)
    ridge(
        [(1125, 960), (1206, 900), (1273, 902), (1351, 847), (1401, 841), (1516, 740), (1600, 696)], floor: h + 5,
        rgb: 0x112344, detail: 4)
    // Modest paper grain, deterministic across builds.
    for _ in 0..<125000 {
        let x = rng.random(w), y = rng.random(h)
        rect(x, y, 0.9, 0.9, rng.random() < 0.5 ? 0xFFFFFF : 0x000000, rng.random(0.066))
    }
}
if galleryOnly {
    // Variations used exclusively for testing the multi-folder gallery.
    palette = [
        0x213C70: 0x1D4C55, 0x667DAA: 0x578F85, 0xD8959E: 0xA4C8A9, 0xFFB48A: 0xF3DC98, 0xFFE2AB: 0xFFF1C7,
        0xFFB576: 0xF4F6B9, 0xCA8292: 0x8EAC9A, 0x94658A: 0x6A9289, 0x95678C: 0x628D83, 0x634F7E: 0x3D7879,
        0x60527F: 0x416961, 0x393D67: 0x345D5D, 0x38416B: 0x2F5E5E, 0xF5AF90: 0xAFC6A4, 0x9C829B: 0x61A699,
        0x476394: 0x2E716D, 0x203D71: 0x184C46, 0x1B2B50: 0x173E40, 0x0D1C3C: 0x0E262F, 0x112344: 0x133438
    ]
    render("Dawn.png", w: 1600, h: 960, scale: 0.6) { ctx in
        ctx.translateBy(x: 1600, y: 0)
        ctx.scaleBy(x: -1, y: 1)
        tide(ctx)
    }
    palette = [
        0x213C70: 0x111F3C, 0x667DAA: 0x243E6A, 0xD8959E: 0x456496, 0xFFB48A: 0x788BB1, 0xFFE2AB: 0xEDCBB4,
        0xFFB576: 0x3E638C, 0xFFEAB1: 0xA8BCD7, 0xCA8292: 0x506994, 0x94658A: 0x344D72, 0x95678C: 0x385277,
        0x634F7E: 0x2A3F67, 0x60527F: 0x273A5C, 0x393D67: 0x1B3054, 0x38416B: 0x203556, 0xF5AF90: 0x7D94B5,
        0x9C829B: 0x4A628A, 0x476394: 0x243963, 0x203D71: 0x11264C, 0xFFF5CB: 0xADC2E8
    ]
    render("BlueHour.png", w: 1600, h: 960, scale: 0.6, tide)
} else {
    render("Tide.png", w: 1600, h: 960, tide)
}
