import CoreGraphics
import Foundation

extension Shot {
    func brand(x: Double, y: Double, scale: Double = 1, dark: Bool = false, reveal: Double = 1) {
        let stacked = tall && dark
        let color = dark ? 0x122040 : 0xffffff
        c.local(x, y, scale) {
            let cx = stacked ? 0.0 : -218
            let cy = stacked ? -142.0 : 0
            let size = (stacked ? 298.0 : 255) * (1.32 - 0.32 * reveal)
            c.saved {
                if dark { c.shadow(23, 40, 0.23, 0x354aa6) }
                c.photo(art.icon, box(cx, cy + 64 * (1 - reveal), size, size))
            }
            c.saved {
                if !dark { c.shadow(4, 15, 0.39) }
                c.label(
                    "Layer", stacked ? 0 : 135, stacked ? 115 : 9, stacked ? 162 : 166,
                    color: color, font: "HelveticaNeue-Bold", tracking: -5)
            }
        }
    }

    func closing() {
        let t = self.t - 4
        // Two parallel edges at the exact slope of the panes in the application icon.
        let travel = h + w * 0.47 + 94
        let clean = t >= 16.44
        if clean {
            c.fade([ink(0xfefeff), ink(0xeaf1ff), ink(0xcbdfff)], .zero, point(0, h))
            c.glow(w * 0.29, h * 0.45, 1160, 0xffffff, 0.85)
            c.glow(w * 0.97, h * 0.8, 1140, 0xa3b7ff, 0.24)
            c.glow(0, h * 0.93, 955, 0x9ee1ff, 0.25)
            let z = land(t, 16.88, 17.66)
            let cy = tall ? 819.0 : 418
            c.layer(ease(t, 16.89, 17.15)) {
                brand(x: w / 2, y: cy + 87 * (1 - z), scale: 1.05 + 0.07 * (1 - z), dark: true, reveal: z)
            }
            let appear = arrive(t, 17.07, 17.77)
            c.layer(ease(t, 17.07, 17.47)) {
                c.label(
                    "Mac 屏幕边缘的置物台", w / 2, (tall ? 1163 : 647) + 57 * (1 - appear),
                    tall ? 62 : 58, color: 0x142540, tracking: 0.2)
            }
            c.layer(ease(t, 17.32, 17.89)) {
                let line = "本机保存   ·   无需注册   ·   免费开源"
                c.label(
                    line, w / 2, (tall ? 1300 : 765) + 32 * (1 - arrive(t, 17.29, 18)), tall ? 36 : 32,
                    color: 0x475d7c, font: "PingFangSC-Medium", tracking: 0.3)
            }
        }
        for i in 0...1 {
            let delay = Double(i) * 0.12
            let lift = ramp(t, 15.86 + delay, 16.43 + delay)
            let exit = ramp(t, 16.425 + delay, 17.02 + delay)
            if lift <= 0 || exit >= 1 { continue }
            let top = travel * (1 - lift - exit) - 38
            let path = CGMutablePath()
            path.addLines(between: [
                point(-30, top + w * 0.47), point(w + 30, top - 14), point(w + 30, top - 14 + travel),
                point(-30, top + w * 0.47 + travel)
            ])
            path.closeSubpath()
            c.saved {
                c.shadow(8, 65, 0.4, 0x233eab)
                c.fillPath(path, ink(0x4966ec))
            }
            c.saved {
                c.addPath(path)
                c.clip()
                let colors =
                    i == 0
                    ? [ink(0x75d7ff), ink(0x2977ff), ink(0x2d29ce), ink(0x1a107a)]
                    : [ink(0xf5fbff), ink(0xb6d6ff), ink(0x789dfb), ink(0x4445dd)]
                c.fade(colors, point(w * 0.2, top + w * 0.28), point(w * 0.7, top + travel))
                c.glow(w * 0.2, top + w * 0.57, 972, i == 0 ? 0x4ae6ff : 0xffffff, 0.65)
                c.glow(w * 0.18, top + travel * 0.83, 860, 0x3030c9, 0.65)
                c.line(path, ink(0xffffff, 0.6), 9)
                c.line(path, ink(0xeaf6ff, 0.23), 20)
            }
        }
    }
}

extension Shot {
    // Poster compositions leave the center clear of playback controls.
    func cover() {
        backdrop()
        c.fade([ink(0x0c1731, 0.62), ink(0x112549, 0)], .zero, tall ? point(0, 1060) : point(1190, 0))
        if tall {
            brand(x: 540, y: 331, scale: 0.91)
            headline("给你的 Mac 添张边桌", x: 540, y: 547, size: 89)
        } else {
            brand(x: 368, y: 317, scale: 0.75)
            headline("给你的 Mac", x: 128, y: 546, size: 119, align: 0)
            headline("添张边桌", x: 128, y: 696, size: 119, align: 0)
        }
        let x = tall ? 508.0 : 1370
        let y = tall ? 1010.0 : 479
        c.local(x, y, tall ? 1.54 : 1.41, -0.048) { trainPanel("ready") }
        let folderX = tall ? 255.0 : 1110
        let folderY = tall ? 1194.0 : 658
        c.local(folderX, folderY, tall ? 1.41 : 1.19, -0.083) {
            drawFolder(c, style: 1, photo: art.tide, inserted: 1)
        }
        let r = box(tall ? 705 : 1530, tall ? 1391 : 841, 505, 139)
        c.local(r.midX, r.midY, 1, 0.078) {
            c.translateBy(x: -r.midX, y: -r.midY)
            card(3, r)
        }
    }
}
