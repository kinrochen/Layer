import CoreGraphics
import Foundation

extension Shot {
    // These are the two menu levels from PluginAddMenu and PluginMenuItems.
    func addMenu(_ show: Double, from: CGPoint) {
        let scale = tall ? 1.75 : 1.73
        let first = point(plusX + (tall ? 52 : 76) * scale, barY - 91 * scale)
        let second = point(first.x + 200 * scale, first.y + 42 * scale)
        let submenu = ease(t, 8.32, 8.48)
        let choice = ease(t, 8.65, 8.84)
        c.layer(show) {
            c.local(first.x, first.y + 16 * (1 - show), scale) {
                window(box(0, 0, 179, 77), radius: 13, color: 0xf7f7fa)
                macLabel("添加文件…", -73, -17, 16)
                macLabel("⌘O", 73, -17, 15, color: 0x6e747d, align: 1)
                c.fillPath(roundPath(box(0, 16, 169, 32), 8), ink(0x007aff, submenu))
                let foreground = submenu < 0.5 ? 0x282832 : 0xffffff
                macLabel("插件", -73, 16, 16, color: foreground)
                macLabel("›", 72, 15, 24, color: foreground, align: 1)
            }
            c.layer(submenu) {
                c.local(second.x, second.y, scale) {
                    window(box(0, 0, 209, 122), radius: 14, color: 0xf7f7fa)
                    c.fillPath(roundPath(box(0, -39, 199, 32), 8), ink(0x007aff, choice))
                    macLabel("夜班列车", -87, -39, 17, color: choice < 0.5 ? 0x282832 : 0xffffff, bold: true)
                    c.fillPath(roundPath(box(0, -17, 183, 1), 0.5), ink(0xa4acbd, 0.68))
                    macLabel("插件库…", -87, 4, 16)
                    macLabel("安装本地插件…", -87, 37, 16)
                }
            }
        }
        let p = ramp(t, 7.15, 7.75)
        let q = ramp(t, 7.84, 8.32)
        let r = ramp(t, 8.42, 8.96)
        let x = mix(from.x, plusX, p) + (first.x + 18 - plusX) * q + (second.x - first.x - 46) * r
        let y = mix(from.y, barY, p) - 68 * sin(.pi * p) + (first.y + 16 * scale - barY) * q - 13 * scale * r
        cursor(x, y, alpha: ease(t, 7.15, 7.34) - ease(t, 9.02, 9.25), hit: t < 8.4 ? 7.75 : 9, size: 0.86)
        title("插件也能摆上桌", 7.27, 9.36, y: tall ? 268 : 189, size: tall ? 80 : 66)
    }

    // Real plugin pixels are sampled on demand, never retained as hundreds of decoded bitmaps.
    func trainPanel(_ frame: String) {
        let image = source(".work/promo/train/" + frame + ".png")
        let outer = box(0, 0, 516, 418)
        let tile = roundPath(outer, 19)
        c.saved {
            c.shadow(12, 29, 0.31)
            c.fillPath(tile, ink(0xf0f2f6))
        }
        c.saved {
            c.addPath(tile)
            c.clip()
            glyph("Puzzle", -236, -191, 17)
            macLabel("夜班列车", -222, -191, 13, color: 0x192434, bold: true)
            for x in [232.0, 236, 240] { c.fillPath(roundPath(box(x, -191, 2.3, 2.3), 1.15), ink(0x424957)) }
            c.photo(image, box(0, 18, 516, 382))
        }
        c.line(tile, ink(0xffffff, 0.63), 1)
    }

    func train(_ focus: Double) {
        let p = land(t, 9.03, 9.79)
        let dim = focus * 0.51
        c.fillPath(roundPath(page, 0), ink(0x08152b, dim))
        let x = tall ? mid : mix(1462, 1329, focus)
        let y = (tall ? mix(1261, 973, focus) : 526) + 133 * (1 - p)
        let z = mix(tall ? 1.18 : 1.34, tall ? 1.71 : 1.83, focus) * (0.83 + 0.17 * p)
        let actionTimes = [9.9, 10.04, 10.19, 10.33, 10.48, 10.62]
        let count = actionTimes.filter { t >= $0 }.count
        let before = count == 0 ? "ready-empty" : "ready-" + String(count)
        let frame = t < 11.25 ? before : String(min(285, Int((t - 11.25) * 30 + 0.0001)))
        c.layer(ease(t, 9.04, 9.38)) {
            c.local(x, y, z) {
                trainPanel(frame)
                if t > 9.73 && t < 11.23 {
                    c.fillPath(roundPath(box(-209 + 14 * Double(count), 117, 1.3, 17), 0.6), ink(0x066edf))
                }
            }
        }
        let move = ramp(t, 10.55, 11.24)
        let cx = mix(-197, 185, move)
        let cy = mix(118, 174.9, move) - 27 * sin(.pi * move)
        let leave = ease(t, 11.32, 11.91)
        let approach = 1 - ramp(t, 9.37, 9.73)
        cursor(
            x + z * cx - 92 * approach + 48 * leave, y + z * cy + 95 * approach + 82 * leave,
            alpha: ease(t, 9.39, 9.59) - leave, hit: t < 10 ? 9.73 : 11.25, size: 0.87)

        let tx = tall ? mid : 448.0
        let ty = tall ? 323.0 : 459.0
        c.layer(ease(t, 9.47, 9.86) - ease(t, 13.17, 13.51)) {
            let shift = 39 * (1 - arrive(t, 9.41, 10.1))
            headline("给自己 25 分钟", x: tx, y: ty + shift, size: tall ? 83 : 79)
            headline("写封邀请函", x: tx, y: ty + 110 + shift, size: tall ? 83 : 79)
        }
    }
}
