// Local desktop props for the film only. Read system bundles, never the user's
// desktop, Dock preferences, or application data. No app is opened.
import AppKit
import UniformTypeIdentifiers

let destination = URL(fileURLWithPath: ".work/promo/mac", isDirectory: true)
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
let core = "/System/Library/CoreServices/"
let types = core + "CoreTypes.bundle/Contents/Resources/"
let canvas = NSRect(x: 0, y: 0, width: 160, height: 160)

func write(_ image: NSImage, _ name: String, tint: NSColor? = nil, bundle: String? = nil) throws {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 160, pixelsHigh: 160, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    let size = image.size
    let scale = 160 / max(size.width, size.height)
    let rect = canvas.insetBy(dx: (160 - size.width * scale) / 2, dy: (160 - size.height * scale) / 2)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current?.imageInterpolation = .high
    image.draw(in: rect, from: .zero, operation: .copy, fraction: 1)
    if let tint {
        tint.setFill()
        canvas.fill(using: .sourceAtop)
    }
    NSGraphicsContext.restoreGraphicsState()
    // Some headless hosts return an almost transparent dashed placeholder from
    // NSWorkspace. Read the bundle's own ICNS before writing any such image.
    if let bundle, (bitmap.colorAt(x: 80, y: 80)?.alphaComponent ?? 0) < 0.5 {
        let app = Bundle(path: bundle)
        let resource = app?.object(forInfoDictionaryKey: "CFBundleIconFile") as? String ?? "AppIcon"
        let filename = resource.hasSuffix(".icns") ? resource : resource + ".icns"
        let path = bundle + "/Contents/Resources/" + filename
        guard let icon = NSImage(contentsOfFile: path) else {
            fatalError("No icon for \(name) at \(path). Run the icon script in a macOS desktop session.")
        }
        try write(icon, name)
        return
    }
    let png = bitmap.representation(using: .png, properties: [:])!
    try png.write(to: destination.appendingPathComponent(name + ".png"))
}

let apps = [
    ("Finder", core + "Finder.app"), ("Safari", "/Applications/Safari.app"),
    ("Mail", "Mail"), ("Messages", "Messages"), ("Photos", "Photos"), ("Notes", "Notes"),
    ("Music", "Music"), ("Settings", "System Settings"), ("Preview", "Preview"), ("Maps", "Maps"),
    ("Reminders", "Reminders"), ("AppStore", "App Store"),
]
for (name, app) in apps {
    let path = app.hasPrefix("/") ? app : "/System/Applications/\(app).app"
    // Safari is a symlink on some macOS versions. Resolve it before requesting
    // its icon to avoid including Finder's alias badge in the Dock.
    let bundle = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    let image = FileManager.default.fileExists(atPath: bundle)
        ? NSWorkspace.shared.icon(forFile: bundle)
        : NSWorkspace.shared.icon(for: .application)
    try write(image, name, bundle: bundle)
}
let folder = NSWorkspace.shared.icon(for: .folder)
try write(NSImage(contentsOfFile: types + "DownloadsFolder.icns") ?? folder, "Downloads")
try write(NSImage(contentsOfFile: types + "GenericFolderIcon.icns") ?? folder, "PlainFolder")
let bin = NSImage(contentsOfFile: types + "TrashIcon.icns")
    ?? NSImage(contentsOfFile: core + "Dock.app/Contents/Resources/trashempty@2x.png")
    ?? NSImage(named: NSImage.trashEmptyName)!
try write(bin, "Trash")

// Use the installed system's glyphs, with alternate names for earlier macOS releases.
let symbols = [
    "MenuApple": "apple.logo", "MenuWifi": "wifi", "MenuBattery": "battery.100",
    "MenuSearch": "magnifyingglass", "MenuControl": "switch.2",
    "FileRecents": "clock", "FileApps": "app.dashed", "FileDesktop": "menubar.dock.rectangle",
    "FileDocuments": "doc", "FileDownloads": "arrow.down.circle", "FileAirDrop": "airdrop",
    "FileCloud": "icloud", "Back": "chevron.left", "Forward": "chevron.right",
    "ViewGrid": "square.grid.2x2", "ViewList": "list.bullet", "Share": "square.and.arrow.up",
    "More": "ellipsis.circle", "Paperclip": "paperclip", "Send": "paperplane", "Add": "plus",
    "Puzzle": "puzzlepiece.extension", "Folder": "folder", "Chevron": "chevron.right",
    "Format": "textformat", "FilmPhoto": "photo.on.rectangle",
]
let fallback = [
    "Puzzle": "puzzlepiece", "FilmPhoto": "photo", "MenuControl": "slider.horizontal.3",
    "FileDesktop": "desktopcomputer", "FileAirDrop": "antenna.radiowaves.left.and.right",
    "FileApps": "square.grid.2x2",
]
let blue = NSColor(srgbRed: 0.02, green: 0.43, blue: 0.97, alpha: 1)
for (name, symbol) in symbols {
    if name == "FileAirDrop", let icon = NSImage(contentsOfFile: types + "SidebarAirDrop.icns") {
        try write(icon, name, tint: blue)
        continue
    }
    let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        ?? NSImage(systemSymbolName: fallback[name] ?? "circle", accessibilityDescription: nil)!
    let config = NSImage.SymbolConfiguration(pointSize: 128, weight: .medium)
    let color = name.hasPrefix("Menu") ? NSColor.white :
        (name.hasPrefix("File") ? blue : NSColor(white: 0.23, alpha: 1))
    try write(glyph.withSymbolConfiguration(config) ?? glyph, name, tint: color)
}
