import CoreGraphics
import Foundation

extension Shot {
    // A draft in the destination app. Its slot coordinates are also the drag endpoints.
    func draft(_ dropped: Double) {
        let body = box(0, 0, 977, 580)
        window(body, radius: 29)
        lights(-451, -246)
        glyph("Send", -296, -247, 38)
        macLabel("新邮件", -5, -246, 26, bold: true, align: 0.5)
        for (i, g) in ["Format", "Paperclip", "FilmPhoto", "More"].enumerated() {
            glyph(g, 230 + Double(i) * 70, -247, 34)
        }
        c.setFillColor(ink(0xd8dce3))
        for y in [-202, -133, -64, 6] { c.fill(CGRect(x: -463, y: y, width: 926, height: 1)) }
        for (i, name) in ["收件人", "抄送", "主题"].enumerated() {
            let y = -167.0 + Double(i) * 69
            macLabel(name, -359, y, 23, color: 0x676974, align: 1)
            if i == 0 {
                c.fillPath(roundPath(box(-291, y, 97, 40), 12), ink(0xe5f0ff))
                macLabel("小夏", -320, y, 22, color: 0x145398)
                macLabel("⌄", -268, y - 3, 18, color: 0x145398)
            }
            if i == 2 { macLabel("周五一起去看《海面余晖》？", -330, y, 25) }
        }
        let sentence = "晚上七点，二号厅见。"
        let count = min(sentence.count, max(0, Int((t - 15.07) * 17)))
        macLabel(String(sentence.prefix(count)), -444, 64, 29)
        c.fillPath(roundPath(box(-441 + 29 * Double(count), 64, 3, 34), 1), ink(0x3b79ef, 1 - dropped))
        let outline = roundPath(box(0, 174, 904, 140), 21)
        let over = ease(t, 16.53, 16.82) - ease(t, 17.0, 17.29)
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

    func tray(_ amount: Double) {
        let enter = land(t, 14.90, 15.58)
        let move = ramp(t, 16.00, 17.0)
        let drop = ease(t, 16.95, 17.11)
        let scale = tall ? 0.675 : 0.76
        let x = mix(w + 418, tall ? mid : 1550, enter)
        let y = (tall ? 662.0 : 555) + 47 * (1 - enter)
        let draftX = tall ? mid : 629.0
        let draftY = tall ? 1276.0 : 562.0
        let size = tall ? 0.91 : 1.06
        let startX = x - 247 * scale
        let startY = y + 100 * scale
        let endY = draftY + 174 * size
        c.layer(amount) {
            c.local(draftX, draftY + 60 * (1 - enter), size) { draft(drop) }
            c.local(x, y, scale) {
                c.saved {
                    c.shadow(25, 56, 0.42)
                    c.photo(art.tray, box(0, 0, 720, 860), radius: 54)
                }
                let hover = ease(t, 15.72, 15.94) - ease(t, 16.18, 16.54)
                c.fillPath(roundPath(box(-257, 94, 162, 48), 13), ink(0x1a65ba, 0.16 * hover))
            }
            // Lift the two files from the attachment heading and fan them out on release.
            let cx = mix(startX, draftX - 123 * size, move) + (tall ? 151 : 0) * sin(.pi * move)
            let cy = mix(startY, endY - 26, move) - (tall ? 0 : 115) * sin(.pi * move)
            let grip = ease(t, 15.97, 16.16)
            c.layer(grip) {
                for i in [1, 0] {
                    let sign = Double(2 * i - 1)
                    let join = land(t, 16.89, 17.39)
                    let tx = mix(cx + 104 + sign * 14, draftX + sign * 203 * size, join)
                    let ty = mix(cy - 44 + sign * 14, endY, join)
                    c.local(tx, ty, size * mix(0.72, 1, join), sign * 0.09 * (1 - join)) {
                        if drop < 1 { c.shadow(9, 24, 0.24) }
                        attachment(i)
                    }
                }
            }
            let approach = 1 - ramp(t, 15.33, 15.94)
            let finish = ramp(t, 17.13, 17.75)
            let px = mix(cx + approach * 165, x + 281 * scale, finish)
            let py = mix(cy - approach * 135, y - 334 * scale, finish)
            cursor(
                px, py, alpha: ease(t, 15.31, 15.54) - ease(t, 17.84, 18.05),
                hit: t < 16.5 ? 16 : (t < 17.3 ? 17 : 17.75), size: 0.88)
        }
        title("要用时，一起拖走", 15.09, 17.96, y: tall ? 239 : 146, size: tall ? 80 : 75)
    }
}
