import AppKit
import LayerCore
import SwiftUI

/// Only the handle and genuinely empty areas install this view. Card drags
/// keep using PickUpArea, and all visible buttons keep their own mouse events.
struct TrayMoveZone: NSViewRepresentable {
    let model: Workspace
    var resetOnDoubleClick = false

    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ area: Area, context: Context) {
        area.model = model
        area.canReset = resetOnDoubleClick
        area.toolTip = resetOnDoubleClick ? "拖动托盘，双击回到屏幕边缘" : nil
    }

    final class Area: NSView {
        weak var model: Workspace?
        var canReset = false
        private var anchor: CGPoint?
        private var down: CGPoint?
        private var available: Bool {
            guard let window, let model, let host = model.host else { return false }
            return window === host.tray && model.surface == .tray && !model.enteringSheet && !model.outgoing
                && model.previewID == nil && host.plainWindow == nil
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { available ? super.hitTest(point) : nil }
        override func resetCursorRects() {
            if available { addCursorRect(bounds, cursor: .openHand) }
        }
        override func mouseDown(with event: NSEvent) {
            guard available, let window else { return }
            if event.clickCount == 2 && canReset {
                model?.preferences.trayPosition = nil
                return
            }
            anchor = event.locationInWindow
            down = window.convertPoint(toScreen: event.locationInWindow)
        }
        override func mouseDragged(with event: NSEvent) {
            guard available, let host = model?.host, let window, let anchor, let down else { return }
            let mouse = window.convertPoint(toScreen: event.locationInWindow)
            guard host.draggingTray || hypot(mouse.x - down.x, mouse.y - down.y) >= 2 else { return }
            if !host.draggingTray {
                host.draggingTray = true
                WindowMotion.reset(window)
                NSCursor.closedHand.set()
            }
            window.setFrameOrigin(CGPoint(x: (mouse.x - anchor.x).rounded(), y: (mouse.y - anchor.y).rounded()))
        }
        override func mouseUp(with event: NSEvent) {
            anchor = nil
            down = nil
            guard let window, let host = model?.host, host.draggingTray else { return }
            NSCursor.openHand.set()
            host.endTrayDrag(at: window.convertPoint(toScreen: event.locationInWindow))
        }
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil, down != nil {
                model?.host?.draggingTray = false
                down = nil
                anchor = nil
                NSCursor.arrow.set()
            }
            super.viewWillMove(toWindow: newWindow)
        }
    }
}

extension AppDelegate {
    func endTrayDrag(at point: CGPoint) {
        draggingTray = false
        let screens = NSScreen.screens
        guard model.surface == .tray, plainWindow == nil,
            let index = TrayPosition.display(for: point, panel: tray.frame, screens: screens.map(\.frame))
        else { return }
        let screen = screens[index]
        activeScreen = screen
        let visible = screen.visibleFrame
        let proposed = TrayPosition(frame: tray.frame, visible: visible)
        let settled = proposed.frame(visible: visible, size: tray.frame.size)
        model.preferences.trayPosition = TrayPosition(frame: settled, visible: visible)
        refreshChrome()
    }
}
