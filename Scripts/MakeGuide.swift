import AppKit

// A self-contained document for the optional example folder. All titles and times are fictional.
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
var page = CGRect(x: 0, y: 0, width: 595, height: 842)
guard let context = CGContext(folder.appendingPathComponent("Guide.pdf") as CFURL, mediaBox: &page, nil) else { exit(1) }
context.beginPDFPage(nil)
let gfx = NSGraphicsContext(cgContext: context, flipped: false)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = gfx
let ink = NSColor(srgbRed: 0.09, green: 0.14, blue: 0.24, alpha: 1)
let muted = NSColor(srgbRed: 0.32, green: 0.39, blue: 0.51, alpha: 1)
let warm = NSColor(srgbRed: 0.95, green: 0.53, blue: 0.3, alpha: 1)
func type(
    _ value: String, _ x: Double, _ y: Double, _ size: Double, _ weight: NSFont.Weight = .regular, _ color: NSColor = ink,
    _ tracking: Double = 0
) {
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .kern: tracking
    ]
    (value as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: attrs)
}
func rule(_ y: Double) {
    muted.withAlphaComponent(0.22).setFill()
    CGRect(x: 42, y: y, width: 511, height: 0.7).fill()
}
NSColor.white.setFill()
page.fill()
type("TIDAL  FILM  WEEK", 42, 787, 11, .semibold, muted, 3.3)
type("12.19   —   12.28", 440, 787, 12, .medium)
type("潮汐影展", 40, 702, 49, .semibold, ink, 2)
type("放映手册", 433, 714, 23, .medium)
if let image = NSImage(contentsOf: folder.appendingPathComponent("Tide.png")) {
    let rect = CGRect(x: 42, y: 412, width: 511, height: 266)
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).addClip()
    image.draw(in: CGRect(x: 42, y: 392, width: 511, height: 307))
    NSGraphicsContext.restoreGraphicsState()
}
type("今晚场次", 42, 350, 23, .semibold)
type("12 月 24 日   ·   海边放映厅", 360, 353, 14, .regular, muted)
let data = [
    ("17:30", "在退潮前", "纪录短片   /   32 分钟", "一号厅"), ("19:00", "海面余晖", "剧情长片   /   92 分钟", "二号厅"),
    ("21:30", "灯塔以南", "导演交流   /   45 分钟", "一号厅")
]
for (index, item) in data.enumerated() {
    let y = 279.0 - Double(index) * 62.0
    rule(y + 43)
    type(item.0, 42, y, 17, .medium)
    type(item.1, 151, y, 17, .semibold)
    type(item.2, 308, y + 2, 13, .regular, muted)
    type(item.3, 508, y + 2, 13)
}
rule(136)
type("请于开场前十分钟入场。", 42, 98, 13, .medium)
type("Layer  /  练习资料", 42, 41, 11, .medium, muted)
type("本手册为虚构示例", 456, 41, 11, .regular, muted)
NSGraphicsContext.restoreGraphicsState()
context.endPDFPage()
context.closePDF()
