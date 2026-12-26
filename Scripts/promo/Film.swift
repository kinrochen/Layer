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

    func opening(_ edge: Double) {
        let a = 1 - ease(t, 1.41, 1.72)
        if a <= 0 { return }
        let expand = arrive(t, 1.10, 1.27)
        let approach = ramp(t, 0.04, 1.03)
        c.layer(a) {
            c.saved {
                c.clip(to: CGRect(x: 0, y: 0, width: edge, height: h))
                if tall {
                    c.fade([ink(0x091835, 0.8), ink(0x0d1940, 0)], .zero, point(0, 729))
                } else {
                    c.fade([ink(0x061332, 0.84), ink(0x061332, 0)], point(0, h), point(0, 464))
                }
                let x = tall ? mix(540, 458, approach) : 117
                let y = (tall ? 416.0 : 909) + 24 * (1 - arrive(t, 0, 0.63)) - 35 * (1 - a)
                brand(x: tall ? x : 220, y: y - 130, scale: 0.34)
                headline("给你的 Mac 添张边桌", x: x, y: y, size: tall ? 81 : 90, align: tall ? 0.5 : 0)
            }
            c.local(edge, h / 2, tall ? 3.9 : 3.15) {
                let ww = 6 + 26 * expand
                let tab = roundPath(box(-ww / 2, 0, ww, 72 + 16 * expand), 3 + 9 * expand)
                c.saved {
                    c.shadow(2, 9, 0.35)
                    c.fillPath(tab, ink(0x26314c, 0.6))
                }
                c.line(tab, ink(0xffffff, 0.85), 0.75)
                c.fillPath(roundPath(box(-3, 0, 6 - 3.6 * expand, 71 - 13 * expand), 2), ink(0xb1c4eb))
                for i in -1...1 {
                    c.fillPath(CGPath(ellipseIn: box(-3, Double(i) * 5, 2, 2), transform: nil), ink(0x1c2941, 1 - expand))
                }
                let arc = CGMutablePath()
                arc.addArc(
                    center: point(-16, 0), radius: 10.5, startAngle: -.pi / 2,
                    endAngle: -.pi / 2 + 2 * .pi * unit(t, 1.11, 1.50), clockwise: false)
                c.setLineCap(.round)
                c.line(arc, ink(0x5bafff, expand), 1.9)
                let arrow = CGMutablePath()
                arrow.addLines(between: [point(-14.4, -4.6), point(-19, 0), point(-14.4, 4.6)])
                c.line(arrow, ink(0xffffff, expand), 1.8)
            }
            cursor(
                mix(w * 0.48, edge - 12, approach), h * (0.63 - 0.118 * approach) - sin(.pi * approach) * 97,
                hit: -1, size: 1.38)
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

    func preview() {
        let open = ramp(t, 5.91, 6.50)
        let close = ramp(t, 8.29, 8.83)
        let a = ease(t, 5.93, 6.09) - ease(t, 8.47, 8.74)
        let origin = cards[3]
        let show = open - close
        let width = mix(origin.width * 0.62, (tall ? 882 : 975) + (tall ? 54 : 63) * ease(t, 6.18, 8.52), show)
        let height = width * 1447 / 1660
        let x = mix(tall ? mid : 1337, tall ? mid : 1294, show)
        let y = mix(tall ? 985 : 681, tall ? 1050 : 540, show)
        c.layer(a) {
            c.local(x, y, 1, -0.035 * (1 - show)) {
                c.shadow(31, 78, 0.53)
                c.photo(art.pdf, box(0, 0, width, height), radius: width * 0.024)
            }
        }

        let hint = ease(t, 5.77, 6.00) - ease(t, 8.25, 8.48)
        let movement = 1 - arrive(t, 5.73, 6.27)
        let keyX = tall ? mid : 420 - movement * 84
        c.layer(hint) {
            key("空格", keyX, (tall ? 316 : 456) + movement * 51, width: 263, hit: 6)
        }
        c.layer(hint * ease(t, 5.86, 6.17)) {
            headline("翻开看一眼", x: keyX, y: (tall ? 477 : 630) + movement * 51, size: 90)
        }
    }

    func gallery() {
        let exit = ease(t, 14, 14.34)
        let click = exp(-pow((t - 14) * 17, 2))
        let focus = ease(t, 13.31, 13.95)
        c.layer(ease(t, 12.08, 12.43) - exit) {
            for i in [0, 2, 1] {
                let side = Double(i - 1)
                let hero = i == 1
                let delay = hero ? 0 : 0.15
                let p = land(t, 12.04 + delay, 12.92 + delay)
                let scale = (hero ? (tall ? 2.28 : 1.82) : (tall ? 1.63 : 1.34)) * (1.16 - 0.16 * p)
                let x = mid + side * (tall ? 578 : 590) * (1.52 - 0.52 * p + exit * 0.4)
                let y = (tall ? 963.0 : 561) + 94 * (1 - p) + (hero ? -18 * focus : 11)
                let z = scale * (hero ? 1 + focus * 0.065 - click * 0.05 + exit * 0.4 : 1 - focus * 0.045)
                c.local(x, y, z) {
                    c.translateBy(x: 0, y: -113)
                    drawFolder(
                        c, style: i, photo: i == 2 ? art.dawn : art.tide,
                        inserted: hero ? ease(t, 12.17, 12.75) : 1)
                    if !tall || hero {
                        let text = ["影像与文稿", "潮汐影展", "蓝调时刻"][i]
                        c.label(text, 0, 272, hero ? 25 : 26, tracking: 0.45)
                    }
                }
            }
            let p = ramp(t, 13.20, 13.94)
            cursor(mid + mix(345, 65, p), (tall ? 1040 : 627) + mix(223, 0, p), alpha: ease(t, 13.12, 13.45), hit: 14)
        }
        if tall {
            title("换个项目", 12.46, 14.15, y: 324)
            title("换张桌", 12.56, 14.15, y: 434)
        } else {
            title("换个项目，换张桌", 12.47, 14.14, y: 148, size: 82)
        }
    }

    func render() {
        if t < 16.44 {
            backdrop()
            if t < 10.20 || t > 14 { board() }
            title("待会儿要用的，先放这儿", 2.25, 4.90, size: tall ? 70 : 80)
            if t >= 5.45 && t <= 8.85 { preview() }
            if t >= 9.0 && t < 9.89 {
                let start = arrive(t, 9.0, 9.31)
                c.layer(ease(t, 9, 9.18) - ease(t, 9.72, 9.89)) {
                    c.local(mid - 115, (tall ? 238.0 : 114) + 24 * (1 - start), 0.75) {
                        for (i, name) in ["⇧", "⌘", "C"].enumerated() {
                            key(name, Double(i - 1) * 116, 0, width: 98, hit: 9.63 + Double(i) * 0.04)
                        }
                        c.label("多选托盘", 358, 0, 66)
                    }
                }
            }
            if t >= 9.78 && t <= 12.52 { tray() }
            if t >= 12 && t <= 14.55 { gallery() }
            title("再回来，还在原位", 14.25, 16.32, size: tall ? 79 : 84)
        }
        if t >= 15.85 { closing() }
    }
}
