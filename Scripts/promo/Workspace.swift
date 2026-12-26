import CoreGraphics
import Foundation

struct Shot {
    let art: Art
    let c: CGContext
    let tall: Bool
    let t: Double
    var w: Double { tall ? 1080 : 1920 }
    var h: Double { tall ? 1920 : 1080 }
    var mid: Double { tall ? 508 : 960 }
    var page: CGRect { CGRect(x: 0, y: 0, width: w, height: h) }

    // Keep the same four items, but reflow them inside the vertical title/action safe area.
    var cards: [CGRect] {
        tall
            ? [box(mid, 638, 750, 500), box(mid, 995, 750, 170), box(mid, 1159, 750, 114), box(mid, 1328, 750, 180)]
            : [box(650, 563, 878, 585), box(1430, 356, 556, 230), box(1430, 562, 556, 132), box(1430, 775, 556, 244)]
    }

    func backdrop() {
        let blur = ease(t, 5.6, 6.28) - ease(t, 8.28, 8.84) + ease(t, 9.72, 10.21) - ease(t, 12.02, 12.62)
        let z = 1.06 + 0.047 * sin(t * 0.86) + 0.08 * blur
        let width = max(w, h * 1.6) * z
        let rect = box(w / 2 - (tall ? 245 : 0) + 15 * cos(t * 0.76), h * 0.502, width, width * 0.625)
        if blur < 1 { c.photo(art.ridge, rect) }
        if blur > 0 {
            c.saved {
                c.setAlpha(blur)
                c.photo(art.mist, rect)
            }
        }
        let desktop = ease(t, 9.78, 10.29) - ease(t, 12.06, 12.61)
        c.saved {
            c.setAlpha(desktop * 0.82)
            let width = max(w, h * 5 / 3) * 1.12
            if desktop > 0 { c.photo(art.coast, box(w / 2, h * 0.55, width, width * 0.6)) }
        }
        c.fade([ink(0x04122c, 0.60), ink(0x13223f, 0.22), ink(0x041227, 0.42)], point(0, 0), point(0, h))
        if desktop > 0 && !tall {
            c.fade([ink(0x111633, desktop * 0.52), ink(0x111633, 0)], .zero, point(1150, 0))
        }
    }

    // Seamless pullback from the illustration into its frame on the canvas.
    func poster(_ rect: CGRect) {
        let pull = ramp(t, 1.42, 2.54)
        let front = 1 - pull
        let drift = arrive(t, 0, 2.02)
        let width = (tall ? 3470.0 : 2260.0) - drift * (tall ? 150 : 200)
        let img = rect.insetBy(dx: 12, dy: 12)
        let final = CGRect(x: img.minX, y: img.minY, width: img.width, height: img.width * 0.6)
        let x = mix(final.midX, tall ? 302 - 97 * drift : 1020 - 78 * drift, front)
        let y = mix(final.midY, h * 0.5 + 24 * (1 - drift), front)
        let s = mix(final.width, width, front) / final.width
        let edge = w - (tall ? 172 : 100) * ease(t, 0.2, 1.02)
        c.saved {
            if t < 1.93 {
                let limit = mix(edge, w + 5, ease(t, 1.60, 1.93))
                c.clip(to: CGRect(x: 0, y: 0, width: limit, height: h))
            }
            c.local(x, y, s) {
                c.translateBy(x: -final.midX, y: -final.midY)
                if t > 1.54 {
                    surface(rect)
                    let baseline = (rect.maxY + final.maxY) / 2
                    c.label("海面余晖.png", rect.minX + 24, baseline, 22, color: 0x131b29, align: 0)
                    c.label(
                        "1600 × 960", rect.maxX - 106, baseline, 18, color: 0x424b58, font: "HelveticaNeue-Medium", align: 1
                    )
                    dots(rect.maxX - 31, baseline)
                }
                c.photo(art.tide, final, radius: 15)
                if t < 2.55 {
                    c.local(final.minX, final.minY, final.width / 1600) {
                        c.glow(414, 489, 85, 0xffb34d, front * (0.42 + 0.27 * sin(6 * t)))
                        for i in 0..<68 {
                            let u = Double(i) / 68
                            let a = sin(6 * t + Double(i) * 13.4)
                            let cx = 951 + (32 + u * 110) * sin(345 * u) + a * 7
                            c.fillPath(
                                roundPath(box(cx, 579 + u * 280, 7 + (a + 1) * 11, 1.4), 0.7),
                                ink(0xfff8d8, front * (1 - u) * (0.28 + a * 0.27)))
                        }
                    }
                }
            }
        }
        if t < 1.84 { opening(edge) }
    }

    func surface(_ rect: CGRect, note: Bool = false) {
        let outline = roundPath(rect, 25)
        c.saved {
            c.shadow(19, 54, 0.45)
            c.fillPath(outline, ink(0x152138, 0.86))
        }
        c.saved {
            c.addPath(outline)
            c.clip()
            let colors = note ? [ink(0xffeab2), ink(0xfff4d6)] : [ink(0xf5f6f7), ink(0xe5e9ed)]
            c.fade(colors, point(rect.midX, rect.minY), point(rect.midX, rect.maxY))
        }
        c.line(outline, ink(0xffffff, 0.7), 1.3)
    }

    func dots(_ x: Double, _ y: Double) {
        for i in -1...1 {
            c.fillPath(CGPath(ellipseIn: box(x + Double(i) * 7, y, 3.8, 3.8), transform: nil), ink(0x343b42, 0.8))
        }
    }

    func card(_ i: Int, _ r: CGRect) {
        if i == 0 {
            poster(r)
            return
        }
        surface(r, note: i == 1)
        c.local(r.minX, r.minY) {
            dots(r.width - 34, i == 1 ? 38 : r.height / 2)
            switch i {
            case 1:
                c.label("“", 29, 39, 50, color: 0x795424, font: "Georgia-Bold", align: 0)
                c.label("摘录", 68, 38, 21, color: 0x7d5932, align: 0)
                let serif = "Songti SC Bold"
                if tall {
                    c.label("把「今晚场次」放到首屏。", 30, 108, 38, color: 0x382312, font: serif, align: 0)
                } else {
                    c.label("把「今晚场次」", 30, 93, 39, color: 0x382312, font: serif, align: 0)
                    c.label("放到首屏。", 30, 146, 39, color: 0x382312, font: serif, align: 0)
                    c.label("刚刚", 30, 202, 17, color: 0x7d5932, font: "PingFangSC-Medium", align: 0)
                }
            default:
                let link = i == 2
                let yy = r.height / 2
                let width = (r.height - 30) * 0.706
                let x = link ? 111.0 : width + 55
                if link {
                    c.photo(art.compass, box(59, yy, 66, 66), radius: 33)
                } else {
                    let thumb = art.sheet
                    c.saved {
                        c.shadow(3, 10, 0.15)
                        c.photo(thumb, box(26 + width / 2, yy, width, r.height - 30))
                    }
                }
                c.label(link ? "影展排期与场地" : "放映手册.pdf", x, yy - 20, tall ? 31 : 27, color: 0x162336, align: 0)
                c.label(
                    link ? "tide.example" : "PDF  ·  1 页  ·  仅引用", x, yy + 23, tall ? 24 : 21,
                    color: 0x455065, font: "PingFangSC-Medium", align: 0)
            }
        }
    }

    func selection(_ r: CGRect, _ alpha: Double) {
        if alpha <= 0 { return }
        let rect = r.insetBy(dx: -4, dy: -4)
        c.line(roundPath(rect, 28), ink(0x8ad9ff, alpha), 4)
        for x in [rect.minX, rect.maxX] {
            for y in [rect.minY, rect.maxY] {
                let handle = CGPath(ellipseIn: box(x, y, 12, 12), transform: nil)
                c.fillPath(handle, ink(0xffffff, alpha))
                c.line(handle, ink(0x68beff, alpha), 2)
            }
        }
    }

    func board() {
        let returning = t > 13
        let focus = ease(t, 4.65, 5.60) - ease(t, 8.16, 8.95)
        let hide = ease(t, 5.54, 5.93) - ease(t, 8.47, 8.84) + ease(t, 9.78, 10.03)
        let alpha = returning ? ease(t, 14.20, 14.47) : 1 - hide
        guard alpha > 0 else { return }
        let group = returning ? land(t, 14.02, 14.94) : 1
        let z = (1 + focus * (tall ? 0.17 : 0.24) + 0.022 * ease(t, 2.6, 4.96) - 0.16 * hide) * mix(0.21, 1, group)
        let origin = cards[3]
        let offset = (tall ? 0 : -200.0) * focus
        let up = (tall ? -385.0 : -139) * focus
        let drag = ramp(t, 9.0, 9.65)
        let x0 = cards[0].minX - 42
        let y0 = cards.map(\.minY).min()! - 38
        let x1 = mix(x0, origin.maxX + 46, drag)
        let y1 = mix(y0, origin.maxY + 36, drag)
        c.layer(alpha) {
            c.local(mid + offset, h / 2 + up, z) {
                c.translateBy(x: -mid, y: -h / 2)
                for (i, r) in cards.enumerated() {
                    let beat = 2.50 + Double(i) * 0.50
                    let start = returning ? 14.04 + Double(i) * 0.035 : beat - (i == 3 ? 0.59 : 0.40)
                    let shown = i == 0 ? 1 : ease(t, start, start + 0.25)
                    let p: Double
                    if i == 3 && !returning {
                        p = ramp(t, start, 4.00)
                    } else {
                        p = (i == 0 && !returning) ? 1 : land(t, start, start + 0.69)
                    }
                    if shown <= 0 { continue }
                    let drop = (i == 0 && !returning) ? 0.012 * sin((t - 2.48) * 12) * max(0, 1 - abs(t - 2.58) * 4) : 0
                    let slope = i % 2 == 0 ? -0.10 : 0.10
                    let dx = (1 - p) * (returning ? mid - r.midX : (i == 3 ? -493 : 191))
                    let dy =
                        (1 - p) * (returning ? h / 2 - r.midY : (i == 3 ? 300 : 96))
                        - (i == 3 && !returning ? 99 * sin(.pi * p) : 0)
                    let press = i == 3 ? 0.025 * exp(-pow((t - 5.50) * 18, 2)) + 0.026 * exp(-pow((t - 4) * 17, 2)) : 0
                    if i == 3 && !returning {
                        let snap = ease(t, 3.83, 3.97) - ease(t, 4.03, 4.22)
                        if snap > 0 {
                            let guide = CGMutablePath()
                            let bounds = tall ? cards[0] : cards[1]
                            for x in [r.minX, r.maxX] {
                                guide.move(to: point(x, bounds.minY - 17))
                                guide.addLine(to: point(x, r.maxY + 19))
                            }
                            c.line(guide, ink(0x8ddaff, 0.84 * snap), 2)
                        }
                    }
                    c.layer(shown) {
                        c.local(r.midX + dx, r.midY + dy, 0.84 + 0.16 * p + drop - press, (1 - p) * slope) {
                            c.translateBy(x: -r.midX, y: -r.midY)
                            card(i, r)
                            if i == 3 {
                                let drift = ramp(t, 4.22, 5.42)
                                let x = r.minX + r.width * mix(0.75, tall ? 0.56 : 0.43, drift)
                                let y = r.midY + mix(28, -9, drift) + 27 * sin(drift * .pi)
                                cursor(x, y, alpha: ease(t, 3.43, 3.60) - ease(t, 5.55, 5.81), hit: 4)
                            }
                            let hit = x1 > r.minX && y1 > r.minY && !returning
                            selection(r, hit ? 1 : (i == 3 ? ease(t, 5.48, 5.54) - ease(t, 8.93, 9.0) : 0))
                        }
                    }
                }
                if t > 8.55 && t < 10 {
                    if drag > 0 && drag < 1 {
                        let marquee = roundPath(CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0), 8)
                        c.fillPath(marquee, ink(0x61acff, 0.15))
                        c.line(marquee, ink(0x90dcff, 0.92), 2)
                    }
                    cursor(x1, y1, alpha: ease(t, 8.60, 8.94) - ease(t, 9.68, 9.85), hit: 9)
                }
            }
        }
        let bar = ease(t, 3.73, 4.13) - ease(t, 4.66, 5.01) + ease(t, 14.5, 14.91) - ease(t, 16.1, 16.42)
        if bar > 0 {
            c.saved {
                c.setAlpha(bar)
                let width = tall ? 482.0 : 422.0
                let y = (tall ? 1538.0 : 988) + (1 - bar) * 22
                c.shadow(7, 19, 0.24)
                c.photo(art.toolbar, box(mid, y, width, width * 56 / 376), radius: width * 28 / 376)
            }
        }
    }
}
