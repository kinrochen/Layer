import CoreGraphics
import Foundation

extension Shot {
    // A draft in the destination app. Its slot coordinates are also the drag endpoints.
    func draft(_ dropped: Double) {
        let body = box(0, 0, 900, 538)
        let contour = roundPath(body, 31)
        c.saved {
            c.shadow(18, 68, 0.39)
            c.fillPath(contour, ink(0xfdfdff))
        }
        c.saved {
            c.addPath(contour)
            c.clip()
            c.setFillColor(ink(0xeff1f6))
            c.fill(CGRect(x: -450, y: -269, width: 900, height: 87))
        }
        for (i, rgb) in [0xff605a, 0xffbc39, 0x27c840].enumerated() {
            c.fillPath(CGPath(ellipseIn: box(-404 + Double(i) * 36, -225, 21, 21), transform: nil), ink(rgb))
        }
        c.label("新邮件", 0, -225, 32, color: 0x1e2b40)
        c.setFillColor(ink(0xd8dce3))
        for y in [-182, -106, -30] { c.fill(CGRect(x: -450, y: y, width: 900, height: 1)) }
        for (i, name) in ["收件人", "主题"].enumerated() {
            let y = -144.0 + Double(i) * 76
            c.label(name, -304, y, 26, color: 0x626b79, font: "PingFangSC-Regular", align: 1)
            c.label(
                i == 0 ? "小夏" : "周五一起去看《海面余晖》？", -269, y, 29, color: 0x17243c,
                font: "PingFangSC-Medium", align: 0)
        }
        c.label("晚上七点，二号厅见。", -404, 39, 34, color: 0x19243b, font: "PingFangSC-Regular", align: 0)
        c.fillPath(roundPath(box(-86, 39, 3, 38), 1), ink(0x3b79ef, 1 - dropped))
        let outline = roundPath(box(0, 161, 820, 134), 21)
        let over = ease(t, 11.02, 11.32) - ease(t, 11.48, 11.82)
        c.fillPath(outline, ink(0x428dfb, 0.09 * over))
        c.line(outline, ink(0x428dfb, over), 3)
    }

    func attachment(_ i: Int) {
        let tile = roundPath(box(0, 0, 382, 109), 16)
        c.saved {
            c.shadow(4, 12, 0.12)
            c.fillPath(tile, ink(0xedf3fc))
        }
        c.photo(i == 0 ? art.tide : art.sheet, box(-129, 0, i == 0 ? 92 : 62, i == 0 ? 62 : 88), radius: 6)
        c.label(i == 0 ? "海面余晖.png" : "放映手册.pdf", -57, 0, 28, color: 0x263757, align: 0)
    }

    func tray() {
        let enter = land(t, 9.80, 10.58)
        let exit = ramp(t, 12.03, 12.39)
        let slide = land(t, 9.91, 10.61)
        let move = ramp(t, 10.56, 11.52)
        let drop = ease(t, 11.47, 11.65)
        let shrink = 1 - 0.26 * move
        let scale = (tall ? 0.78 : 0.91) * (tall ? shrink : 1)
        let x = mix(w + 448, tall ? mid : 1508, enter)
        let y = (tall ? 673.0 - 89 * move : 602.0) + 88 * (1 - enter)
        let draftX = (tall ? mid : 591) - (tall ? 0 : 460) * (1 - slide)
        let draftY = tall ? 1299 + 219 * (1 - slide) - 146 * move : 595
        let size = tall ? 0.95 : 1.05
        let startX = x - 247 * scale
        let startY = y + 100 * scale
        let endY = draftY + 161 * size
        c.layer(1 - exit) {
            c.layer(ease(t, 9.89, 10.12)) {
                c.local(draftX, draftY, size) { draft(drop) }
            }
            c.layer(ease(t, 9.82, 10.09)) {
                c.local(x, y, scale) {
                    c.saved {
                        c.shadow(25, 56, 0.42)
                        c.photo(art.tray, box(0, 0, 720, 860), radius: 54)
                    }
                    let hover = ease(t, 10.24, 10.45) - ease(t, 10.75, 11.01)
                    c.fillPath(roundPath(box(-257, 94, 162, 48), 13), ink(0x1a65ba, 0.16 * hover))
                }
            }
            // Lift the two files from the attachment heading and fan them out on release.
            let cx = mix(startX, draftX - 123 * size, move) + (tall ? 154 : 0) * sin(.pi * move)
            let cy = mix(startY, endY - 26, move) - (tall ? 0 : 115) * sin(.pi * move)
            let grip = ease(t, 10.47, 10.72)
            c.layer(grip) {
                for i in [1, 0] {
                    let sign = Double(2 * i - 1)
                    let join = land(t, 11.39, 11.97)
                    let tx = mix(cx + 114 + sign * 14, draftX + sign * 201 * size, join)
                    let ty = mix(cy - 44 + sign * 14, endY, join)
                    c.local(tx, ty, size * mix(0.72, 1, join), sign * 0.09 * (1 - join)) {
                        if drop < 1 { c.shadow(9, 24, 0.24) }
                        attachment(i)
                    }
                }
            }
            let approach = 1 - ramp(t, 10.04, 10.49)
            cursor(
                cx + approach * 165 + drop * 125, cy - approach * 135 + drop * 77,
                alpha: ease(t, 10.02, 10.22) - ease(t, 11.55, 11.79), hit: 11.50)
        }
        title("要用时，直接拖走", 9.85, 12.27, y: tall ? 222 : 122, size: tall ? 80 : 78)
    }
}
