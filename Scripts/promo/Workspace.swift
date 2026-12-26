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

    var cards: [CGRect] {
        // The camera first frames the four materials, then opens up to include the tool.
        if tall {
            return [
                box(509, 622, 722, 488), box(335, 974, 375, 162),
                box(710, 974, 334, 162), box(509, 1169, 722, 174)
            ]
        }
        return [
            box(659, 550, 800, 538), box(1351, 370, 526, 192),
            box(1351, 543, 526, 114), box(1351, 722, 526, 209)
        ]
    }

    func backdrop() {
        let z = max(w, h * 1.6)
        let frame = box(w / 2, h / 2, z, z * 0.625)
        c.photo(art.ridge, frame)
        c.fade([ink(0x04122c, 0.64), ink(0x13223f, 0.12), ink(0x041227, 0.38)], point(0, 0), point(0, h))
    }

    func poster(_ rect: CGRect) {
        surface(rect)
        let img = rect.insetBy(dx: 11, dy: 11)
        let photo = CGRect(x: img.minX, y: img.minY, width: img.width, height: img.width * 0.6)
        let baseline = (rect.maxY + photo.maxY) / 2
        c.label("海面余晖.png", rect.minX + 24, baseline, 22, color: 0x131b29, align: 0)
        c.label("1600 × 960", rect.maxX - 106, baseline, 18, color: 0x424b58, font: "HelveticaNeue-Medium", align: 1)
        dots(rect.maxX - 31, baseline)
        c.photo(art.tide, photo, radius: 15)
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
                    c.label("把「今晚场次」", 26, 84, 30, color: 0x382312, font: serif, align: 0)
                    c.label("放到首屏。", 26, 124, 30, color: 0x382312, font: serif, align: 0)
                } else {
                    c.label("把「今晚场次」", 30, 90, 34, color: 0x382312, font: serif, align: 0)
                    c.label("放到首屏。", 30, 134, 34, color: 0x382312, font: serif, align: 0)
                    c.label("刚刚", 30, 170, 16, color: 0x7d5932, font: "PingFangSC-Medium", align: 0)
                }
            default:
                let link = i == 2
                let yy = r.height / 2
                let width = (r.height - 30) * 0.706
                let x = link ? (tall ? 81.0 : 111.0) : width + 55
                if link {
                    c.photo(art.compass, box(tall ? 44 : 59, yy, tall ? 50 : 66, tall ? 50 : 66), radius: 33)
                } else {
                    let thumb = art.sheet
                    c.saved {
                        c.shadow(3, 10, 0.15)
                        c.photo(thumb, box(26 + width / 2, yy, width, r.height - 30))
                    }
                }
                c.label(link ? "影展排期与场地" : "放映手册.pdf", x, yy - 20, link && tall ? 22 : 27, color: 0x162336, align: 0)
                c.label(
                    link ? "tide.example" : "PDF  ·  1 页  ·  仅引用", x, yy + 23, 21,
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

}

extension Shot {
    // Lift the toolbar into the portrait safe area while demonstrating the menu.
    var barY: Double {
        let lift = tall ? 242.0 * (ease(t, 7.1, 7.69) - ease(t, 9.09, 9.5)) : 0
        return h - (tall ? 209 : 174) - lift
    }
    var barScale: Double { tall ? 1.40 : 1.06 }
    var plusX: Double { w / 2 - barScale * 160 }

    func chrome(_ visible: Double) {
        c.layer(visible) {
            c.photo(art.tabs, box(w / 2, 97, 356, 47), radius: 23)
            c.photo(art.controls, box(w - 161, 97, 132, 45), radius: 22.5)
            c.fillPath(roundPath(box(w - 55, 97, 45, 45), 22.5), ink(0x061326, 0.48))
            c.label("×", w - 55, 97, 31, font: "HelveticaNeue")
            c.label("暂存区", 77, 97, 28, align: 0)
            c.local(48, 97) {
                let inbox = CGMutablePath()
                inbox.addLines(between: [
                    point(-14, 10), point(-14, -1), point(-8, -10), point(8, -10),
                    point(14, -1), point(14, 10), point(-14, 10)
                ])
                inbox.addLines(between: [
                    point(-14, -1), point(-6, -1), point(-4, 3), point(4, 3), point(6, -1), point(14, -1)
                ])
                c.line(inbox, ink(0xffffff), 2)
            }
            let count = t < 9.07 ? "4 项" : (t > 14.1 && t < 15.3 ? "选中 4 项" : "4 项 · 1 个插件")
            c.label(count, 38, barY - 9, tall ? 19 : 18, align: 0)
            c.label("空格快速查看", 38, barY + 18, 15, color: 0xccd3df, align: 0)
            c.photo(art.magnification, box(w - 127, barY, 180, 55), radius: 27)
            c.local(w / 2, barY, barScale) {
                c.shadow(5, 13, 0.20)
                c.photo(art.toolbar, box(0, 0, 376, 56), radius: 28)
            }
        }
    }

    func board() {
        let previewing = ease(t, 5.45, 5.91) - ease(t, 6.91, 7.27)
        let inspect = ease(t, 9.16, 9.74) - ease(t, 13.14, 13.90)
        let menu = ease(t, 7.64, 7.95) - ease(t, 9.00, 9.29)
        let insert = ease(t, 9.04, 9.66)
        let pull = ease(t, 3.51, 4.11)
        let zoom = mix(0.95, 1, pull) * mix(1, tall ? 0.77 : 0.681, insert)
        let dx = mix(mid * 0.05, 0, pull) + insert * (tall ? 116.0 : -80)
        let dy = mix(23, 0, pull) + insert * (tall ? 6.0 : 165)
        let opacity = (1 - inspect) * (1 - 0.96 * previewing) * (1 - 0.52 * menu)
        let seek = ramp(t, 4.05, 5.0)
        let pdf = cards[3]
        let x = mix(w - 35, pdf.midX + 74, seek)
        let y = mix(h / 2, pdf.midY, seek) - 86 * sin(.pi * seek)
        let area = cards.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -39, dy: -31)
        let select = ramp(t, 14, 14.72)
        let endX = mix(area.minX, area.maxX, select)
        let endY = mix(area.minY, area.maxY, select)
        c.layer(opacity) {
            c.local(dx, dy, zoom) {
                for (i, r) in cards.enumerated() {
                    let on = i == 3 ? ease(t, 4.98, 5.05) - ease(t, 7.43, 7.61) : 0
                    let hit = (endX > r.minX && endY > r.minY && t < 15.4) ? 1.0 : on
                    card(i, r)
                    selection(r, hit)
                }
                if select > 0 && select < 1 {
                    let r = CGRect(x: area.minX, y: area.minY, width: endX - area.minX, height: endY - area.minY)
                    c.fillPath(roundPath(r, 8), ink(0x77bafc, 0.17))
                    c.line(roundPath(r, 8), ink(0xadceff), 2.3)
                }
            }
        }
        chrome(1 - max(inspect, previewing))
        title("图片、链接、文件，都放得下", 3.75, 5.43, y: tall ? 267 : 193, size: tall ? 64 : 61)
        cursor(x, y, alpha: ease(t, 3.62, 3.97) - ease(t, 5.23, 5.49), hit: 5, size: 0.81)
        if previewing > 0 {
            c.fillPath(roundPath(page, 0), ink(0x08172a, 0.44 * previewing))
            preview(previewing)
        }
        if t >= 7.1 && t < 9.42 { addMenu(menu, from: point(x, y)) }
        if t >= 9.03 { train(inspect) }
        if t > 13.62 && t < 15.4 {
            let travel = ramp(t, 13.63, 14.0)
            let cx = dx + zoom * endX + (1 - travel) * 173
            let cy = dy + zoom * endY + (1 - travel) * 30
            cursor(cx, cy, alpha: ease(t, 13.63, 13.89) - ease(t, 14.89, 15.10), hit: 14, size: 0.87)
            c.layer(ease(t, 14.30, 14.56) - ease(t, 15.0, 15.22)) {
                c.local(mid - 103, tall ? 207 : 184, 0.65) {
                    for (i, name) in ["⇧", "⌘", "C"].enumerated() {
                        key(name, Double(i - 1) * 116, 0, width: 98, hit: 14.89 + Double(i) * 0.045)
                    }
                    c.label("多选托盘", 357, 0, 66)
                }
            }
        }
        title("再回来，列车还在走", 18.12, 20.18, y: tall ? 227 : 196, size: tall ? 69 : 64)
    }
}
