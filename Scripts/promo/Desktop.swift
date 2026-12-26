import CoreGraphics
import Foundation

// A clean demo desktop. All Finder items, names and window positions belong to the story.
extension Shot {
    func glyph(_ name: String, _ x: Double, _ y: Double, _ size: Double) {
        guard let img = art.glyphs[name] else { return }
        c.photo(img, box(x, y, size, size))
    }

    func macLabel(
        _ text: String, _ x: Double, _ y: Double, _ size: Double, color: Int = 0x26262a,
        bold: Bool = false, align: Double = 0
    ) {
        c.label(text, x, y, size, color: color, font: bold ? "PingFangSC-Semibold" : "PingFangSC-Regular", align: align)
    }

    func lights(_ x: Double, _ y: Double) {
        for (i, rgb) in [0xff5f57, 0xffbd2e, 0x28c840].enumerated() {
            let p = CGPath(ellipseIn: box(x + 33 * Double(i), y, 20, 20), transform: nil)
            c.fillPath(p, ink(rgb))
            c.line(p, ink(0x000000, 0.10), 1)
        }
    }

    func window(_ rect: CGRect, radius: Double = 30, color: Int = 0xfdfdfe, opacity: Double = 1) {
        let bg = roundPath(rect, radius)
        c.saved {
            c.shadow(24, 63, 0.35, 0)
            c.fillPath(bg, ink(color, opacity))
        }
        c.line(bg, ink(0x000000, 0.17), 1.8)
        c.line(roundPath(rect.insetBy(dx: 1, dy: 1), radius - 1), ink(0xffffff, 0.83), 1.4)
    }

    func wallpaper() {
        let width = max(w, h * 5 / 3)
        c.photo(art.tide, box(w / 2 - (tall ? 295 : 0), h / 2, width, width * 0.6))
        c.fade([ink(0x0b1632, 0.59), ink(0x131733, 0.14), ink(0x080f24, 0.28)], .zero, point(0, h))
    }

    func desktopBars(_ app: String) {
        c.setFillColor(ink(0x09152f, 0.23))
        c.fill(CGRect(x: 0, y: 0, width: w, height: 44))
        glyph("MenuApple", 36, 21, 28)
        let labels = [app, "文件", "编辑", "显示"] + (app == "访达" ? ["前往"] : []) + ["窗口", "帮助"]
        let count = tall ? 4 : labels.count
        for i in 0..<count {
            let x = 79.0 + Double(i) * 88 + (i > 0 && app == "Layer" ? 21 : 0)
            macLabel(labels[i], x, 22, 22, color: 0xffffff, bold: i == 0)
        }
        let offset = tall ? 120.0 : -35
        let rx = w - 455 + offset
        // Layer is a menu-bar application. It does not occupy a Dock slot.
        c.local(rx, 22, 0.8, -0.36) {
            for i in [0.0, 11.0] {
                c.fillPath(roundPath(box(i - 5.5, 0, 8, 25), 3), ink(0xffffff, i == 0 ? 1 : 0.75))
            }
        }
        glyph("MenuBattery", rx + 63, 22, 45)
        glyph("MenuWifi", rx + 120, 22, 33)
        glyph("MenuSearch", rx + 171, 22, 26)
        glyph("MenuControl", rx + 221, 22, 32)
        macLabel(tall ? "17:30" : "9月18日 周五  17:30", w - 25, 22, 22, color: 0xffffff, align: 1)

        let dock = [
            "Finder", "Safari", "Messages", "Mail", "Maps", "Photos", "Notes", "Reminders",
            "Music", "Preview", "AppStore", "Settings", "Downloads", "Trash"
        ]
        c.local(w / 2, h - (tall ? 55 : 60), tall ? 0.91 : 1) {
            let bar = roundPath(box(0, 0, 1050, 100), 33)
            c.saved {
                c.shadow(7, 25, 0.24)
                c.fillPath(bar, ink(0xe9eefa, 0.28))
            }
            c.line(bar, ink(0xffffff, 0.45), 1.6)
            c.fillPath(roundPath(box(357, 0, 1.8, 63), 1), ink(0x181b2b, 0.5))
            for (i, name) in dock.enumerated() {
                let x = -481 + Double(i) * 72.5 + (i >= 12 ? 19 : 0)
                glyph(name, x, -3, 72)
                if [0, 1, 3].contains(i) {
                    c.fillPath(CGPath(ellipseIn: box(x, 38, 6, 6), transform: nil), ink(0xffffff, 0.89))
                }
            }
        }
    }

    // Finder icon view. Both files are selected before a single drag.
    var finderX: Double { tall ? 519 : 880 }
    var finderY: Double { tall ? 884 : 562 }
    var finderScale: Double { tall ? 0.95 : 1.14 }

    func finder() {
        c.local(finderX, finderY, finderScale) {
            let pane = box(0, 0, 988, 492)
            window(pane, radius: 29, color: 0xfafafa)
            c.saved {
                c.addPath(roundPath(box(-370, 0, 228, 472), 23))
                c.clip()
                c.fade([ink(0xe7e8ed), ink(0xf3e8e5), ink(0xe4e7ef)], point(-450, -220), point(-285, 210))
            }
            lights(-451, -203)
            macLabel("个人收藏", -452, -144, 17, color: 0x87848d, bold: true)
            let side = [
                ("FileRecents", "最近使用"), ("FileAirDrop", "隔空投送"), ("FileApps", "应用程序"),
                ("FileDesktop", "桌面"), ("FileDocuments", "文稿"), ("FileDownloads", "下载")
            ]
            for (i, d) in side.enumerated() {
                let y = -102 + Double(i) * 51.5
                if i == 4 { c.fillPath(roundPath(box(-370, y, 204, 44), 12), ink(0x63657b, 0.13)) }
                glyph(d.0, -441, y, 28)
                macLabel(d.1, -409, y, 20)
            }
            glyph("FileCloud", -441, 199, 30)
            macLabel("iCloud 云盘", -409, 199, 20)
            glyph("Back", -211, -202, 25)
            c.layer(0.28) { glyph("Forward", -159, -202, 25) }
            macLabel("潮汐影展", -109, -202, 25, bold: true)
            for (i, g) in ["ViewGrid", "ViewList", "Share", "More"].enumerated() {
                glyph(g, 170 + Double(i) * 62, -202, 31)
            }
            c.layer(0.68) {
                let glass = CGPath(ellipseIn: box(435, -205, 19, 19), transform: nil)
                c.line(glass, ink(0x252636), 3)
                c.local(446, -194, 1, 0.7854) { c.fillPath(roundPath(box(0, 0, 12, 3.5), 1.7), ink(0x252636)) }
            }
            let highlight = ease(t, 0.19, 0.44)
            for (i, text) in ["海面余晖.png", "放映手册.pdf", "场地照片"].enumerated() {
                let x = -115.0 + Double(i) * 228
                if i < 2 {
                    c.fillPath(roundPath(box(x, -39, 194, 158), 12), ink(0x878c97, 0.19 * highlight))
                    c.fillPath(roundPath(box(x, 63, 165, 32), 7), ink(0x0979f9, highlight))
                }
                if i == 2 {
                    glyph("PlainFolder", x, -35, 170)
                } else {
                    let frame = box(x, -39, i == 0 ? 154 : 90, i == 0 ? 92 : 127)
                    c.saved {
                        c.shadow(3, 7, 0.29)
                        c.fillPath(roundPath(frame.insetBy(dx: -4, dy: -4), 3), ink(0xffffff))
                    }
                    c.photo(i == 0 ? art.tide : art.sheet, frame)
                }
                macLabel(text, x, 63, 20, color: i < 2 && highlight > 0.5 ? 0xffffff : 0x25262c, align: 0.5)
            }
            c.setFillColor(ink(0x000000, 0.10))
            c.fill(CGRect(x: -248, y: 193, width: 741, height: 1.3))
            macLabel(highlight > 0.5 ? "已选择 3 项中的 2 项" : "3 项", 119, 219, 17, color: 0x757681, align: 0.5)
        }
    }
}
