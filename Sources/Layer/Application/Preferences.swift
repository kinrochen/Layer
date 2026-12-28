import AppKit
import Carbon.HIToolbox
import LayerCore
import SwiftUI

enum ShortcutAction: UInt32, CaseIterable {
    case toggle = 1, clipboard = 2

    var preference: WritableKeyPath<Preferences, Shortcut> {
        switch self {
        case .toggle: \.shortcut
        case .clipboard: \.clipboardShortcut
        }
    }
    var title: String {
        switch self {
        case .toggle: "呼出或收起 Layer"
        case .clipboard: "剪贴板历史"
        }
    }
}

struct Shortcut: Codable, Equatable {
    var code: UInt32 = 49
    var modifiers: UInt32 = UInt32(optionKey | shiftKey)
    var key = "空格"
    var enabled = true
    static var clipboardDefault: Shortcut {
        var value = Shortcut()
        value.code = UInt32(kVK_ANSI_V)
        value.key = "V"
        value.enabled = false
        return value
    }
    func conflicts(with other: Shortcut) -> Bool {
        enabled && other.enabled && code == other.code && modifiers == other.modifiers
    }
    var label: String { enabled ? combination : "已关闭" }
    var historyNumber: Int? {
        guard enabled, modifiers == UInt32(cmdKey), let number = Int(key), (1...9).contains(number) else { return nil }
        return number
    }
    var combination: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + key
    }
    private static func modifierMask(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var mask: UInt32 = 0
        if flags.contains(.shift) { mask |= UInt32(shiftKey) }
        if flags.contains(.command) { mask |= UInt32(cmdKey) }
        if flags.contains(.option) { mask |= UInt32(optionKey) }
        if flags.contains(.control) { mask |= UInt32(controlKey) }
        return mask
    }
    func matches(_ event: NSEvent) -> Bool {
        enabled && code == event.keyCode && modifiers == Self.modifierMask(event.modifierFlags)
    }
    init() {}
    init?(event: NSEvent) {
        let flags = event.modifierFlags
        guard flags.contains(.option) || flags.contains(.command) || flags.contains(.control),
            let chars = event.charactersIgnoringModifiers, !chars.isEmpty
        else { return nil }
        let printable = chars.unicodeScalars.allSatisfy { !$0.properties.isWhitespace && $0.value >= 33 && $0.value <= 126 }
        guard event.keyCode == 49 || printable else { return nil }
        let mask = Self.modifierMask(flags)
        guard
            mask != UInt32(cmdKey)
                || !["c", "v", "x", "a", "s", "q", "f", "z", "w", "o", "n", "h", "m", ","].contains(chars.lowercased())
        else { return nil }
        self.code = UInt32(event.keyCode)
        self.modifiers = mask
        self.key = event.keyCode == 49 ? "空格" : chars.uppercased()
    }
}

enum EdgeOpening: Hashable { case dwell, click, off }

struct Preferences: Codable, Equatable {
    var side: EdgeSide = .right
    var position = 0.5
    var width = 360.0
    var hoverEnabled = true
    // Keep hoverEnabled for people who disabled the pointer in previous versions.
    var openOnHover: Bool? = true
    var dwellDelay: Double?
    var edgeOpening: EdgeOpening {
        get { !hoverEnabled ? .off : (openOnHover == false ? .click : .dwell) }
        set {
            hoverEnabled = newValue != .off
            openOnHover = newValue == .dwell
        }
    }
    var dwellSeconds: Double {
        get {
            guard let dwellDelay, [0.25, 0.4, 0.65].contains(dwellDelay) else { return 0.4 }
            return dwellDelay
        }
        set { dwellDelay = newValue }
    }
    var placement: EdgePlacement {
        get { EdgePlacement(side: side, position: position) }
        set {
            side = newValue.side
            position = newValue.position
        }
    }
    var showHandle = true
    var paused = false
    var shortcut = Shortcut()
    // Preserve the old one-shot binding, but its consent never covered continuous recording.
    private var storedInboxShortcut: Shortcut?
    private var storedClipboardShortcut: Shortcut?
    var clipboardShortcut: Shortcut {
        get {
            if let storedClipboardShortcut { return storedClipboardShortcut }
            var key = storedInboxShortcut ?? .clipboardDefault
            key.enabled = false
            return key
        }
        set {
            storedClipboardShortcut = newValue
            storedInboxShortcut = nil
        }
    }
    var textScale = 1.0
    var introSeen = false
    var taught = false
    var firstDelete = true
    // Optional for lossless migration of preferences saved by 1.0.
    // nil follows explicit mode changes. A choice in Settings takes precedence.
    var openTrayFirst: Bool?
    var lastModeIsTray: Bool?
    var trayPosition: TrayPosition?
    var prefersTray: Bool { openTrayFirst ?? lastModeIsTray ?? false }
    var backdrop: StudioBackdrop?
    // Older preferences only stored desktopBrightness. Start those users
    // at the same blur strength as a fresh install.
    private var desktopBlur: Double?
    var glassBlur: Double {
        get { min(1, max(0, desktopBlur ?? 0.7)) }
        set { desktopBlur = (min(1, max(0, newValue)) * 100).rounded() / 100 }
    }
    var showDots: Bool?
    var imageText: Bool?
    var discovery: Bool?
    var excludedFolders: Set<UUID>?
    var ignoredMatches: Set<UUID>?
    static let defaultsKey = "layer.preferences.v1"
    static func load(_ defaults: UserDefaults) -> Preferences {
        // 1.1 stored a separate concealment switch alongside the encoded
        // preferences. Its retired field is ignored by Codable.
        let needsMigration = defaults.object(forKey: "layer.concealed") != nil
        if needsMigration { defaults.removeObject(forKey: "layer.concealed") }
        if let data = defaults.data(forKey: defaultsKey),
            var preferences = try? JSONDecoder().decode(Preferences.self, from: data)
        {
            preferences.width = max(320, min(preferences.width, 440))
            preferences.position = max(0, min(preferences.position, 1))
            if ![1, 1.25, 1.5, 2].contains(preferences.textScale) { preferences.textScale = 1 }
            let oldPosition = preferences.openOnHover == nil
            if oldPosition {
                // Up to 1.3.1 an offset was measured against the entire screen.
                // Preserve the physical center when switching to the usable track.
                if let screen = NSScreen.main, !preferences.side.isHorizontal {
                    preferences.position = EdgeSlot.upgradedPosition(
                        preferences.position, screen: screen.frame, visible: screen.visibleFrame)
                }
                preferences.openOnHover = true
            }
            if needsMigration || oldPosition { preferences.save(defaults) }
            return preferences
        }
        var preferences = Preferences()
        preferences.side = defaultSide
        return preferences
    }
    static var defaultSide: EdgeSide {
        guard let s = NSScreen.main else { return .right }
        return s.visibleFrame.maxX < s.frame.maxX - 1 ? .left : .right
    }
    func save(_ defaults: UserDefaults) {
        if let bytes = try? JSONEncoder().encode(self) { defaults.set(bytes, forKey: Self.defaultsKey) }
    }
}

/// Registers one system shortcut without a global keyboard event tap.
final class GlobalShortcut {
    private var handler: EventHandlerRef?
    private var reference: EventHotKeyRef?
    var onPress: (() -> Void)?
    private let identifier: EventHotKeyID
    private var pressedAt: TimeInterval?
    init(_ action: ShortcutAction = .toggle) {
        identifier = EventHotKeyID(signature: 0x4C595230, id: action.rawValue)
        let kinds = action == .clipboard ? [kEventHotKeyPressed, kEventHotKeyReleased] : [kEventHotKeyPressed]
        let events = kinds.map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, ref in
                guard let ref, let event else { return OSStatus(eventNotHandledErr) }
                let target = Unmanaged<GlobalShortcut>.fromOpaque(ref).takeUnretainedValue()
                var id = EventHotKeyID()
                let ok = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                    MemoryLayout<EventHotKeyID>.size, nil, &id)
                guard ok == noErr, id.signature == target.identifier.signature, id.id == target.identifier.id else {
                    return OSStatus(eventNotHandledErr)
                }
                if target.identifier.id == ShortcutAction.toggle.rawValue {
                    DispatchQueue.main.async { [weak target] in target?.onPress?() }
                } else if GetEventKind(event) == UInt32(kEventHotKeyReleased) {
                    target.resetPress()
                } else if target.reference != nil {
                    target.press(at: GetEventTime(event))
                }
                return noErr
            }, numericCast(events.count), events, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
    // Carbon can open the panel and AppKit can receive the next key event.
    // A fresh, non-repeating panel keyDown also recovers a missing Carbon release.
    func press(at timestamp: TimeInterval, fromPanel: Bool = false) {
        guard pressedAt == nil || (fromPanel && pressedAt != timestamp) else { return }
        pressedAt = timestamp
        onPress?()
    }
    func resetPress() { pressedAt = nil }
    @discardableResult
    func update(_ shortcut: Shortcut) -> Bool {
        resetPress()
        if let ref = reference {
            UnregisterEventHotKey(ref)
            reference = nil
        }
        guard shortcut.enabled else { return true }
        guard handler != nil else { return false }
        // A shared registration could show history when another app's shortcut fires.
        let options = identifier.id == ShortcutAction.clipboard.rawValue ? UInt32(kEventHotKeyExclusive) : 0
        return RegisterEventHotKey(
            shortcut.code, shortcut.modifiers, identifier, GetApplicationEventTarget(), options, &reference) == noErr
    }
    deinit {
        if let ref = reference { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}
