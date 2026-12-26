import CoreGraphics
import Foundation

extension Shot {
    func cursor(_ x: Double, _ y: Double, alpha: Double = 1, hit: Double, size: Double = 1) {
        guard alpha > 0 else { return }
        let dt = t - hit
        let r = arrive(dt, 0, 0.42)
        let press = exp(-pow(dt * 18, 2))
        c.local(x, y, (tall ? 1.19 : 1) * size) {
            if dt > 0 && r < 1 {
                let circle = CGPath(ellipseIn: box(0, 0, 96 * r, 96 * r), transform: nil)
                c.fillPath(circle, ink(0x92caff, 0.26 * (1 - r)))
                c.line(circle, ink(0xffffff, 0.9 * (1 - r)), 3)
            }
            c.saved {
                c.setAlpha(alpha)
                c.scaleBy(x: 1 - press * 0.22, y: 1 - press * 0.22)
                c.rotate(by: 0.015)
                let path = CGMutablePath()
                path.addLines(between: [
                    .zero, point(0, 41), point(10, 31.3), point(17.3, 48), point(25.7, 44),
                    point(18.3, 28.6), point(32, 28.6)
                ])
                path.closeSubpath()
                c.setLineJoin(.round)
                c.shadow(2, 5, 0.44, 0)
                c.line(path, ink(0xffffff), 6.4)
                c.setShadow(offset: .zero, blur: 0, color: nil)
                c.fillPath(path, ink(0x08090c))
            }
        }
    }

    func headline(_ title: String, x: Double, y: Double, size: Double, align: Double = 0.5) {
        c.saved {
            c.shadow(4, 18, 0.23)
            c.label(title, x, y, size, tracking: -1.5, align: align)
        }
    }

    func title(_ title: String, _ start: Double, _ end: Double, y: Double? = nil, size: Double? = nil) {
        let appear = arrive(t, start, start + 0.46)
        let leave = ease(t, end - 0.23, end)
        c.layer(ease(t, start, start + 0.23) - leave) {
            let top = y ?? (tall ? 261.0 : 132)
            headline(title, x: mid, y: top + (1 - appear) * 54 - leave * 38, size: size ?? (tall ? 84 : 86))
        }
    }

    func key(_ symbol: String, _ x: Double, _ y: Double, width: Double, hit: Double) {
        let depth = exp(-pow((t - hit) * 13, 2))
        let bg = box(x, y, width, 94)
        c.saved {
            c.shadow(10, 23, 0.31)
            c.fillPath(roundPath(bg.offsetBy(dx: 0, dy: 7), 21), ink(0x9bacc5))
        }
        let top = bg.offsetBy(dx: 0, dy: depth * 6)
        let path = roundPath(top, 21)
        c.saved {
            c.addPath(path)
            c.clip()
            c.fade([ink(0xffffff), ink(0xe0eafa)], point(x, top.minY), point(x, top.maxY))
        }
        c.line(path, ink(0xffffff, 0.88), 1.8)
        c.label(
            symbol, x, top.midY, symbol == "空格" ? 44 : 51, color: 0x132342,
            font: symbol == "C" ? "HelveticaNeue-Medium" : "PingFangSC-Medium")
    }

    func render() {
        if t < 20.44 {
            let open = ease(t, 3.46, 3.92)
            let trayAmount = ease(t, 14.94, 15.35) - ease(t, 17.81, 18.25)
            let boardAmount = open - trayAmount
            wallpaper()
            if open < 1 { opening() }
            if trayAmount > 0 { tray(trayAmount) }
            if boardAmount > 0 {
                c.layer(boardAmount) {
                    c.saved {
                        c.clip(to: CGRect(x: 0, y: 44, width: w, height: h - (tall ? 147 : 161)))
                        backdrop()
                        board()
                    }
                }
            }
            let app = t < 3.68 ? "访达" : (t > 15.17 && t < 18 ? "邮件" : "Layer")
            desktopBars(app)
        }
        if t > 19.85 { closing() }
    }

    func opening() {
        let grip = w - 6
        let lift = ease(t, 1.00, 1.17)
        let slide = ramp(t, 1.05, 2.06)
        let release = ease(t, 2.49, 2.69)
        let leave = ramp(t, 2.51, 2.87) - ramp(t, 2.88, 3.10)
        let hover = ease(t, 3.08, 3.20)
        let pop = ease(t, 2.0, 2.16) - ease(t, 2.5, 2.67)
        let targetY = h / 2
        let sourceX = finderX + finderScale * 116
        let sourceY = finderY - finderScale * 31
        let x = mix(sourceX, grip - 24, slide) - 123 * leave - 142 * (1 - ramp(t, 0.08, 0.92))
        let y = mix(sourceY, targetY, slide) - 96 * sin(.pi * slide) + 62 * leave + 137 * (1 - ramp(t, 0.08, 0.92))

        c.layer(1 - ease(t, 3.46, 3.86)) {
            finder()
            let intro = 1 - ease(t, 1.10, 1.38)
            c.layer(intro) {
                let action = 24 * (1 - arrive(t, 0, 0.6))
                let anchor = (tall ? 343.0 : 167.0) + action
                if tall {
                    brand(x: 540, y: anchor - 119, scale: 0.41)
                } else {
                    brand(x: 484, y: anchor, scale: 0.415)
                }
                headline("给你的 Mac 添张边桌", x: tall ? 540 : 1111, y: anchor, size: tall ? 82 : 83)
            }
            title("拖到屏边，先放这儿", 1.19, 3.59, y: tall ? 333 : 170, size: tall ? 80 : 75)
            c.local(grip - 21 * hover, targetY) {
                let rect = box(0, 0, 11 + 43 * hover, 129 + 14 * hover)
                let tab = roundPath(rect, 5 + 13 * hover)
                c.saved {
                    c.shadow(4, 10, 0.43)
                    c.fillPath(tab, ink(0x1a3851, 0.67))
                }
                c.line(tab, ink(0xffffff, 0.8), 1.3)
                for dy in [-40.0, 0, 40] {
                    c.fillPath(roundPath(box(20.5 * hover, dy, 5, 34), 2.5), ink(0xe1eaff))
                }
                c.layer(hover) {
                    let arc = CGMutablePath()
                    arc.addArc(
                        center: point(-6, 0), radius: 17, startAngle: -.pi / 2,
                        endAngle: -.pi / 2 + 2 * .pi * unit(t, 3.08, 3.48), clockwise: false)
                    c.line(arc, ink(0x7dbfff), 3.5)
                    c.label("‹", -7, -1, 37, font: "HelveticaNeue-Medium")
                }
            }
            c.layer(pop) {
                c.local(w - 200 + 86 * (1 - pop), targetY, tall ? 0.98 : 1.07) {
                    window(box(0, 0, 324, 229), radius: 31, color: 0xf7faff)
                    c.saved {
                        c.setLineDash(phase: 0, lengths: [9, 7])
                        c.line(roundPath(box(0, 0, 296, 202), 20), ink(0x1679ea), 2.8)
                    }
                    glyph("FileDownloads", 0, -52, 61)
                    macLabel("放入暂存区", 0, 13, 31, color: 0x0a69cf, bold: true, align: 0.5)
                    macLabel("2 个文件", 0, 61, 23, color: 0x566277, align: 0.5)
                }
            }
            c.layer(lift * (1 - release)) {
                let side = ease(t, 1.46, 2.10)
                let stackX = mix(x + 56 - 143 * side, w - 175, release)
                let stackY = mix(y + 54 - side * 258, targetY, release)
                let scale = (1.05 - 0.37 * side) * (1 - 0.81 * release)
                c.local(stackX, stackY, scale * (tall ? 0.86 : 1)) {
                    for i in [1, 0] {
                        c.local(i == 0 ? -43 : 37, i == 0 ? -12 : 14, 1, i == 0 ? -0.098 : 0.125) {
                            let icon = box(0, 0, i == 0 ? 160 : 103, i == 0 ? 96 : 146)
                            window(icon.insetBy(dx: -4, dy: -4), radius: 6)
                            c.photo(i == 0 ? art.tide : art.sheet, icon)
                        }
                    }
                    c.fillPath(roundPath(box(88, -51, 48, 48), 24), ink(0xf23840))
                    c.label("2", 88, -51, 29)
                }
            }
            cursor(x, y, hit: t < 2 ? 1 : 2.5, size: 0.78)
        }
    }

    func preview(_ show: Double) {
        let origin = cards[3]
        let k = mix(0.22, 1, show)
        let x = mix(origin.midX, tall ? mid : 1244, show)
        let y = mix(origin.midY, tall ? 1050 : 521, show)
        c.layer(show) {
            c.local(x, y, k) {
                c.shadow(23, 60, 0.55)
                let width = (tall ? 898.0 : 917.0) + 35 * ease(t, 5.5, 7)
                c.photo(art.pdf, box(0, 0, width, width * 1447 / 1660), radius: 22)
            }
            let left = tall ? mid : 425
            key("空格", left, (tall ? 339 : 418) + 36 * (1 - show), width: 254, hit: 5.56)
            headline("翻开看一眼", x: left, y: tall ? 507 : 590, size: tall ? 80 : 77)
        }
    }
}
