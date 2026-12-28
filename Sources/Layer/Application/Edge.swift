import AppKit
import LayerCore
import SwiftUI

/// Only the visible grip accepts a press at rest. Mouse-only notifications arm
/// the larger drop destination for incoming drags, never for moving the grip.
@MainActor
final class EdgeController {
    weak var model: Workspace?
    var surfaces: [EdgeSurface] = []
    private var mouseMonitor: Any?
    private var localMonitor: Any?
    private var frontObserver: NSObjectProtocol?
    private var feedback: NSPanel?
    private var lastSlot: EdgeSlot?
    private var lastSequence: Int?
    private var awake = false
    private var draggingButton = false
    private weak var held: EdgeSurface?
    var holdingHandle: Bool { held != nil }
    private var lastDisplay: Bool?
    private var lastCount = -1
    private let observesPointer: Bool
    var currentPointer: CGPoint? { observesPointer ? NSEvent.mouseLocation : nil }

    init(model: Workspace, observesPointer: Bool = true) {
        self.model = model
        self.observesPointer = observesPointer
    }
    func stop() {
        awake = false
        held = nil
        lastDisplay = nil
        if let monitor = mouseMonitor {
            NSEvent.removeMonitor(monitor)
            mouseMonitor = nil
        }
        if let monitor = localMonitor {
            NSEvent.removeMonitor(monitor)
            localMonitor = nil
        }
        if let frontObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(frontObserver)
            self.frontObserver = nil
        }
        surfaces.forEach { $0.dispose() }
        surfaces.removeAll()
        hideFeedback()
        lastSlot = nil
        draggingButton = false
    }
    func rebuild() {
        stop()
        guard let model, !model.preferences.paused, model.host?.suspended == false else { return }
        let all = NSScreen.screens
        for screen in all {
            guard
                let slot = EdgeSlot.resolve(
                    screen: screen.frame, visible: screen.visibleFrame,
                    neighbors: all.map(\.frame), side: model.preferences.side, position: model.preferences.position)
            else { continue }
            surfaces.append(EdgeSurface(slot: slot, owner: self))
        }
        guard !surfaces.isEmpty else { return }
        awake = true
        guard observesPointer else {
            update(force: true)
            return
        }
        let mask: NSEvent.EventTypeMask = [
            .mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp,
            .rightMouseDown, .otherMouseDown, .scrollWheel
        ]
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in self?.pointer(event.type) }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.localPointer(event)
            return event
        }
        frontObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.update(force: true) }
        }
        update(force: true)
    }
    private var shouldDisplay: Bool {
        guard let model, awake, model.surface == .hidden, !model.preferences.paused, !model.enteringSheet,
            !model.outgoing, model.host?.suspended != true, model.host?.showingSettings != true,
            model.host?.trackingStatusMenu != true, model.host?.clipboard.panel == nil
        else { return false }
        let options = NSApp.currentSystemPresentationOptions
        return !options.contains(.fullScreen) && !options.contains(.hideMenuBar)
    }
    var canHover: Bool {
        guard let model, model.preferences.showHandle, model.preferences.hoverEnabled, !draggingButton, held == nil,
            !observesPointer || NSEvent.pressedMouseButtons == 0
        else { return false }
        return shouldDisplay
    }
    func update(force: Bool = false) {
        guard let model else { return }
        let display = shouldDisplay
        let count = model.state.cards.values.contains { $0.folderID == Folder.inboxID && $0.deletedAt == nil } ? 1 : 0
        guard force || lastDisplay != display || count != lastCount else { return }
        lastCount = count
        lastDisplay = display
        if !display {
            draggingButton = false
            held = nil
        }
        for edge in surfaces {
            if display && (held == nil || held === edge) {
                edge.present(nonempty: count > 0, visible: model.preferences.showHandle)
            } else {
                edge.hide()
            }
        }
    }
    func beginHandlePress(_ edge: EdgeSurface) -> Bool {
        guard held == nil, !draggingButton, shouldDisplay, model?.preferences.showHandle == true else { return false }
        held = edge
        for other in surfaces where other !== edge { other.cancelDwell() }
        return true
    }
    func finishHandlePress(_ edge: EdgeSurface, at point: CGPoint, placement: EdgePlacement?) {
        guard held === edge else { return }
        held = nil
        guard let model, shouldDisplay else {
            update(force: true)
            return
        }
        if let placement, model.preferences.placement != placement {
            // A preference write synchronously replaces all the surfaces. Only
            // write on release, then apply the hover latch to the new panels.
            model.preferences.placement = placement
        }
        update(force: true)
        for surface in surfaces { surface.waitForExit(ifOver: point) }
    }
    @discardableResult
    func cancelHandlePress() -> Bool {
        guard let held else { return false }
        held.endHandlePress(at: currentPointer ?? held.slot.center, cancelled: true)
        return true
    }
    func localPointer(_ event: NSEvent) {
        pointer(event.type, source: event.window)
    }
    private func pointer(_ type: NSEvent.EventType, source: NSWindow? = nil) {
        guard lastDisplay == true, let model, model.surface == .hidden else { return }
        if held != nil {
            // If AppKit loses a mouse-up (e.g. another app takes over the
            // drag), the next ordinary move restores the last saved position.
            if type == .rightMouseDown || type == .otherMouseDown
                || (type == .mouseMoved && NSEvent.pressedMouseButtons & 1 == 0)
            {
                cancelHandlePress()
            }
            return
        }
        if type == .leftMouseDown, let source, let grip = surfaces.first(where: { $0.panel === source }) {
            grip.cancelDwell()
            return
        }
        switch type {
        case .leftMouseDown, .leftMouseDragged:
            if !draggingButton {
                draggingButton = true
                for s in surfaces { s.arm(true) }
            }
        case .leftMouseUp:
            draggingButton = false
            // A live NSDraggingInfo keeps its own destination until AppKit concludes the drop.
            // Ordinary clicks should leave no window in the way of the next mouse-down.
            for s in surfaces { s.arm(false) }
        case .mouseMoved:
            if draggingButton {
                draggingButton = false
                for s in surfaces { s.arm(false) }
            }
            guard model.preferences.hoverEnabled, model.preferences.showHandle else { return }
            let p = NSEvent.mouseLocation
            for s in surfaces { s.pointer(p) }
        case .rightMouseDown, .otherMouseDown, .scrollWheel:
            for s in surfaces { s.cancelDwell() }
        default: break
        }
    }
    func open(_ slot: EdgeSlot) {
        guard let model, shouldDisplay else { return }
        model.open(as: model.openingSurface, screen: NSScreen.screens.first { $0.frame == slot.frame })
    }
    func drop(_ board: NSPasteboard, slot: EdgeSlot, sequence: Int) -> Bool {
        guard sequence != lastSequence, shouldDisplay, let model else { return false }
        lastSequence = sequence
        lastSlot = slot
        draggingButton = false
        for surface in surfaces { surface.arm(false) }
        return model.accept(board)
    }
    func anchor(on screen: NSScreen) -> CGRect? {
        let options = NSApp.currentSystemPresentationOptions
        guard !options.contains(.fullScreen), !options.contains(.hideMenuBar) else { return nil }
        return surfaces.first(where: { $0.slot.frame == screen.frame })?.slot.handle
    }
    func notice(_ notice: Notice?) {
        guard let notice, let model, model.surface == .hidden, model.host?.suspended != true else {
            hideFeedback()
            return
        }
        let picture = !notice.error && model.quickCard?.image != nil
        showFeedback(height: picture ? 248 : (notice.error ? 126 : 102))
    }
    func showProgress() {
        guard model?.host?.suspended != true else { return }
        showFeedback(height: 78)
    }
    private func showFeedback(height: Double) {
        guard let model, model.surface == .hidden,
            let screen = NSScreen.screens.first(where: { $0.frame == lastSlot?.frame }) ?? AppDelegate.pointerScreen
        else { return }
        let s = lastSlot?.side ?? model.preferences.side
        let bounds = screen.visibleFrame
        let coordinate = lastSlot?.coordinate ?? Double(s.isHorizontal ? bounds.midX : bounds.midY)
        let frame = EdgeSlot.tray(visible: bounds, side: s, at: coordinate, width: 322, height: height)
        let panel: NSPanel
        if let feedback {
            panel = feedback
        } else {
            panel = NSPanel(
                contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.level = .floating
            panel.backgroundColor = .clear
            panel.isReleasedWhenClosed = false
            panel.isRestorable = false
            panel.hasShadow = true
            panel.hidesOnDeactivate = false
            panel.becomesKeyOnlyIfNeeded = true
            panel.collectionBehavior = [.moveToActiveSpace, .transient, .ignoresCycle]
            let root = NSHostingView(rootView: QuickReceipt(model: model))
            root.sizingOptions = []
            panel.contentView = root
            feedback = panel
        }
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
    }
    func hideFeedback() { feedback?.orderOut(nil) }
}

@MainActor
final class EdgeSurface {
    let slot: EdgeSlot
    weak var owner: EdgeController?
    let panel: NSPanel
    let view: EdgeView
    private var wait: DispatchWorkItem?
    private var autoOpen: DispatchWorkItem?
    private var dwellOrigin: CGPoint?
    private var requiresExit = false
    private var retract: DispatchWorkItem?
    private var dragExpand: DispatchWorkItem?
    private var armed = false
    private var showing = false
    private var displayed = false
    private var receiving: Int?
    private var isDrop = false
    private var press: EdgeHandleDrag?

    init(slot: EdgeSlot, owner: EdgeController) {
        self.slot = slot
        self.owner = owner
        panel = NSPanel(
            contentRect: slot.handle, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .transient, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        view = EdgeView(frame: CGRect(origin: .zero, size: slot.handle.size))
        view.edge = self
        view.side = slot.side
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.button)
        view.setAccessibilityLabel("Layer 屏边把手")
        view.setAccessibilityHelp("按住拖到任意位置，松开自动贴到最近的屏边。右键可调整唤起设置。")
        let container = NSView(frame: view.bounds)
        let glass = NSVisualEffectView(frame: view.bounds)
        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 12
        glass.layer?.cornerCurve = .continuous
        glass.layer?.masksToBounds = true
        glass.isHidden = true
        view.glass = glass
        for child in [glass, view] as [NSView] {
            child.autoresizingMask = [.width, .height]
            container.addSubview(child)
        }
        panel.contentView = container
        view.registerForDraggedTypes(Exchange.registration)
    }
    func present(nonempty: Bool, visible: Bool) {
        if !displayed, requiresExit, let point = owner?.currentPointer, !overTab(point) { requiresExit = false }
        displayed = true
        view.full = nonempty
        view.showHint = visible
        view.needsDisplay = true
        if press == nil && !showing && receiving == nil { reset() }
        panel.orderFrontRegardless()
    }
    func hide() {
        displayed = false
        armed = false
        if press != nil, owner?.currentPointer != nil { NSCursor.arrow.set() }
        press = nil
        cancel()
        reset()
        panel.orderOut(nil)
    }
    func dispose() {
        hide()
        view.edge = nil
        view.unregisterDraggedTypes()
    }
    func cancelDwell() {
        guard dwellOrigin != nil || wait != nil || autoOpen != nil else { return }
        wait?.cancel()
        wait = nil
        autoOpen?.cancel()
        autoOpen = nil
        dwellOrigin = nil
        view.endProgress()
    }
    func cancel() {
        cancelDwell()
        retract?.cancel()
        retract = nil
        dragExpand?.cancel()
        dragExpand = nil
        receiving = nil
    }
    func arm(_ enable: Bool) {
        guard displayed, press == nil else { return }
        armed = enable
        if enable { cancelDwell() }
        if receiving == nil && !showing { setRestingFrame() }
    }
    private func setRestingFrame() {
        // Keep the noninteractive margins of the 14 × 176 file destination
        // out of the way of scrollbars and ordinary desktop clicks.
        let frame = armed ? slot.drop : slot.handle
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        panel.ignoresMouseEvents = !displayed || (!armed && !view.showHint)
    }
    private func reset() {
        cancelDwell()
        isDrop = false
        showing = false
        receiving = nil
        view.valid = false
        view.moving = false
        view.side = slot.side
        view.target?.removeFromSuperview()
        view.target = nil
        setRestingFrame()
        view.expanded = false
        view.needsDisplay = true
    }
    func waitForExit(ifOver point: CGPoint) {
        if overTab(point) { requiresExit = true }
    }
    func beginHandlePress(at point: CGPoint) {
        guard displayed, view.showHint, press == nil, receiving == nil, !isDrop,
            (showing ? slot.tab : slot.handle).insetBy(dx: -1, dy: -1).contains(point),
            owner?.beginHandlePress(self) == true
        else { return }
        cancel()
        armed = false
        view.superview?.layer?.removeAnimation(forKey: "edge")
        press = EdgeHandleDrag(
            start: point, slot: slot, displays: NSScreen.screens.map { ($0.frame, $0.visibleFrame) })
    }
    func moveHandle(to point: CGPoint) {
        guard displayed, press != nil else { return }
        press?.update(at: point)
        guard let target = press?.destination?.slot else { return }
        if !view.moving {
            view.moving = true
            view.expanded = true
            showing = true
            // All displays share this preference. Keep one pickup visible
            // while crossing screens, then restore all eligible handles.
            owner?.update(force: true)
            if owner?.currentPointer != nil { NSCursor.closedHand.set() }
        }
        if view.side != target.side {
            view.side = target.side
            view.needsDisplay = true
        }
        if panel.frame != target.tab { panel.setFrame(target.tab, display: false) }
    }
    func endHandlePress(at point: CGPoint, cancelled: Bool = false) {
        guard var press, let owner else { return }
        self.press = nil
        if !cancelled { press.update(at: point) }
        let click = !cancelled && !press.moved && panel.frame.insetBy(dx: -2, dy: -2).contains(point)
        let placement = cancelled ? nil : press.destination?.placement
        if view.moving, owner.currentPointer != nil { NSCursor.arrow.set() }
        if click && owner.model?.preferences.hoverEnabled == true {
            owner.finishHandlePress(self, at: point, placement: nil)
            clicked()
        } else {
            reset()
            owner.finishHandlePress(self, at: point, placement: placement)
        }
    }
    private func overTab(_ point: CGPoint) -> Bool { slot.tab.insetBy(dx: -3, dy: -3).contains(point) }
    func pointer(_ p: CGPoint, location: @escaping @MainActor () -> CGPoint = { NSEvent.mouseLocation }) {
        guard displayed, receiving == nil, !armed, press == nil, owner?.holdingHandle != true else { return }
        let overTab = overTab(p)
        if requiresExit {
            if overTab { return }
            requiresExit = false
        }
        if showing {
            if overTab {
                retract?.cancel()
                retract = nil
            } else if retract == nil {
                let item = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.retract = nil
                    if self.receiving == nil { self.reset() }
                }
                retract = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: item)
            }
        }
        guard let preferences = owner?.model?.preferences else { return }
        let automatic = preferences.edgeOpening == .dwell
        let zone = automatic ? slot.trigger : slot.hover
        guard zone.contains(p), owner?.canHover == true else {
            cancelDwell()
            return
        }
        if let origin = dwellOrigin {
            if !automatic || sufficientlyStill(p, origin: origin) { return }
            cancelDwell()
        }
        guard automatic || !showing else { return }
        dwellOrigin = p
        let delay = preferences.dwellSeconds
        let begin = DispatchTime.now()
        if !showing {
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.wait = nil
                guard self.stillOverHandle(location(), in: zone, automatic: automatic) else {
                    self.cancelDwell()
                    return
                }
                self.showing = true
                self.panel.setFrame(self.slot.tab, display: false)
                self.view.expanded = true
                self.view.needsDisplay = true
                self.panel.ignoresMouseEvents = false
                self.view.reveal(distance: 27, duration: 0.12)
                if automatic { self.view.beginProgress(duration: delay - 0.12) }
            }
            wait = item
            DispatchQueue.main.asyncAfter(deadline: begin + (automatic ? 0.12 : 0.32), execute: item)
        } else if automatic {
            view.beginProgress(duration: delay)
        }
        guard automatic else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.autoOpen = nil
            guard self.showing, self.stillOverHandle(location(), in: zone, automatic: true) else {
                self.cancelDwell()
                if self.receiving == nil && !self.armed { self.reset() }
                return
            }
            self.clicked()
        }
        autoOpen = item
        DispatchQueue.main.asyncAfter(deadline: begin + delay, execute: item)
    }
    private func sufficientlyStill(_ point: CGPoint, origin: CGPoint) -> Bool {
        abs(point.x - origin.x) <= 6 && abs(point.y - origin.y) <= 6
    }
    private func stillOverHandle(_ point: CGPoint, in zone: CGRect, automatic: Bool) -> Bool {
        guard displayed, !armed, receiving == nil, let dwellOrigin, owner?.canHover == true, zone.contains(point)
        else { return false }
        return !automatic || sufficientlyStill(point, origin: dwellOrigin)
    }
    func clicked() {
        guard displayed, view.showHint, press == nil, !isDrop, receiving == nil,
            owner?.model?.preferences.hoverEnabled == true
        else { return }
        requiresExit = true
        cancel()
        armed = false
        reset()
        owner?.open(slot)
    }
    func configure() {
        guard displayed, view.showHint, press == nil, !isDrop, receiving == nil else { return }
        cancel()
        reset()
        owner?.model?.host?.showSettings(tab: 1)
    }
    func entered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard displayed, press == nil, owner?.holdingHandle != true, sender.draggingSource == nil,
            owner?.model?.surface == .hidden
        else { return [] }
        let operation = Exchange.operation(for: sender)
        guard !operation.isEmpty else { return [] }
        cancelDwell()
        retract?.cancel()
        retract = nil
        if receiving == sender.draggingSequenceNumber { return view.valid ? operation : [] }
        receiving = sender.draggingSequenceNumber
        let hint = Exchange.hint(sender.draggingPasteboard)
        view.valid = hint.valid
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.receiving != nil, self.displayed else { return }
            self.isDrop = true
            self.view.expanded = false
            self.panel.setFrame(self.slot.target, display: false)
            let panel = NSHostingView(
                rootView: DropPlate(
                    name: "暂存区", description: hint.detail, invalid: !hint.valid, edge: true))
            panel.sizingOptions = []
            panel.frame = self.view.bounds
            panel.autoresizingMask = [.width, .height]
            self.view.target = panel
            self.view.addSubview(panel)
            self.view.reveal(distance: 26, duration: 0.12)
        }
        dragExpand?.cancel()
        dragExpand = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09, execute: item)
        return hint.valid ? operation : []
    }
    func updated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard displayed, receiving == sender.draggingSequenceNumber, view.valid,
            owner?.model?.surface == .hidden, sender.draggingSource == nil
        else { return [] }
        return Exchange.operation(for: sender)
    }
    func ended(_ sequence: Int?) {
        guard press == nil else { return }
        if let sequence, receiving != sequence { return }
        cancel()
        armed = NSEvent.pressedMouseButtons & 1 != 0
        reset()
    }
    func perform(_ sender: NSDraggingInfo) -> Bool {
        guard !updated(sender).isEmpty else { return false }
        let board = sender.draggingPasteboard
        let number = sender.draggingSequenceNumber
        // A small twitch after dropping should not also open the workspace.
        requiresExit = true
        cancel()
        armed = false
        reset()
        return owner?.drop(board, slot: slot, sequence: number) ?? false
    }
}

final class EdgeView: NSView {
    weak var edge: EdgeSurface?
    weak var glass: NSVisualEffectView?
    private var progress: CAShapeLayer?
    var expanded = false {
        didSet {
            glass?.isHidden = !expanded
            window?.invalidateCursorRects(for: self)
            if !expanded { superview?.layer?.removeAnimation(forKey: "edge") }
        }
    }
    var full = false
    var side: EdgeSide = .right
    var showHint = true
    var valid = false
    var moving = false {
        didSet {
            guard oldValue != moving else { return }
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
    }
    weak var target: NSView?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func hitTest(_ p: NSPoint) -> NSView? { frame.contains(p) ? self : nil }
    override var mouseDownCanMoveWindow: Bool { false }
    private func desktopPoint(_ event: NSEvent) -> CGPoint? {
        // Use the event's screen point. Re-reading the moving panel's local
        // coordinates as a delta would compound movement as it snaps.
        window?.convertPoint(toScreen: event.locationInWindow)
    }
    override func mouseDown(with event: NSEvent) {
        guard target == nil else { return }
        if event.modifierFlags.contains(.control) {
            edge?.configure()
        } else if let point = desktopPoint(event) {
            edge?.beginHandlePress(at: point)
        }
    }
    override func mouseDragged(with event: NSEvent) {
        if let point = desktopPoint(event) { edge?.moveHandle(to: point) }
    }
    override func mouseUp(with event: NSEvent) {
        if let point = desktopPoint(event) { edge?.endHandlePress(at: point) }
    }
    override func rightMouseDown(with event: NSEvent) { edge?.configure() }
    override func cancelOperation(_ sender: Any?) { edge?.owner?.cancelHandlePress() }
    override func accessibilityPerformPress() -> Bool {
        guard let edge, edge.owner?.model?.preferences.hoverEnabled == true, !moving, target == nil else { return false }
        edge.clicked()
        return true
    }
    override func resetCursorRects() {
        guard showHint, target == nil else { return }
        addCursorRect(bounds, cursor: moving ? .closedHand : .openHand)
    }
    func reveal(distance: Double, duration: Double) {
        guard !Motion.reduced, let container = superview else { return }
        container.wantsLayer = true
        let slide = CABasicAnimation(keyPath: side.isHorizontal ? "transform.translation.y" : "transform.translation.x")
        let direction = side.isHorizontal ? side.normal.y : side.normal.x
        slide.fromValue = direction * distance
        slide.toValue = 0
        slide.duration = duration
        slide.timingFunction = .init(controlPoints: 0.2, 0.8, 0.2, 1)
        container.layer?.add(slide, forKey: "edge")
    }
    func beginProgress(duration: Double) {
        endProgress()
        guard !Motion.reduced else { return }
        wantsLayer = true
        let arc = CAShapeLayer()
        arc.frame = bounds
        let path = CGMutablePath()
        path.addArc(
            center: CGPoint(x: bounds.midX, y: bounds.midY), radius: 10.5, startAngle: .pi / 2,
            endAngle: -.pi * 1.5, clockwise: true)
        arc.path = path
        arc.lineCap = .round
        arc.lineWidth = 1.5
        arc.fillColor = nil
        arc.strokeColor = NSColor.controlAccentColor.cgColor
        arc.contentsScale = window?.backingScaleFactor ?? 2
        let fill = CABasicAnimation(keyPath: "strokeEnd")
        fill.fromValue = 0
        fill.toValue = 1
        fill.duration = duration
        arc.add(fill, forKey: "fill")
        layer?.addSublayer(arc)
        progress = arc
    }
    func endProgress() {
        progress?.removeFromSuperlayer()
        progress = nil
    }
    override func draw(_ dirtyRect: NSRect) {
        guard target == nil, expanded || showHint else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        // Draw one right-facing rail in local coordinates and rotate the entire
        // treatment (including the inward chevron) for the other three edges.
        let transform = NSAffineTransform()
        transform.translateX(by: bounds.midX, yBy: bounds.midY)
        switch side {
        case .right: break
        case .left: transform.rotate(byDegrees: 180)
        case .top: transform.rotate(byDegrees: 90)
        case .bottom: transform.rotate(byDegrees: -90)
        }
        transform.concat()
        let depth = side.isHorizontal ? bounds.height : bounds.width
        let rect =
            expanded
            ? NSRect(x: -16, y: -44, width: 32, height: 88)
            : NSRect(x: depth / 2 - EdgeSlot.handleDepth, y: -36, width: EdgeSlot.handleDepth, height: 72)
        let radius: CGFloat = expanded ? 12 : 3
        let shape = NSBezierPath(roundedRect: rect.insetBy(dx: 0.35, dy: 0.4), xRadius: radius, yRadius: radius)
        let solid =
            NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        if expanded {
            NSColor.pair(0xF3F7FF, 0x253042).withAlphaComponent(solid ? 1 : moving ? 0.48 : 0.28).setFill()
            shape.fill()
        }
        let stripe = expanded ? NSRect(x: 12, y: -29, width: 2.5, height: 58) : rect
        let colors =
            full
            ? [NSColor(layer: 0x6385EB), NSColor(layer: 0xCDDDFF), NSColor(layer: 0xFFB486)]
            : [NSColor.pair(0xB1C4EB, 0x9EB4D7)]
        let segment = stripe.height / CGFloat(colors.count)
        for (index, color) in colors.enumerated() {
            color.setFill()
            let mark = NSRect(
                x: stripe.minX, y: stripe.minY + CGFloat(index) * segment,
                width: stripe.width, height: segment - (full ? 0.6 : 0))
            NSBezierPath(roundedRect: mark, xRadius: 2, yRadius: 2).fill()
        }
        NSColor.black.withAlphaComponent(0.32).setStroke()
        shape.lineWidth = 1.1
        shape.stroke()
        NSColor.white.withAlphaComponent(expanded ? 0.73 : 0.84).setStroke()
        shape.lineWidth = 0.6
        shape.stroke()
        if moving {
            NSColor.controlAccentColor.withAlphaComponent(0.8).setStroke()
            shape.lineWidth = 1.6
            shape.stroke()
            NSColor.labelColor.withAlphaComponent(0.83).setFill()
            for x: CGFloat in [-3, 3] {
                for y: CGFloat in [-6, 0, 6] {
                    NSBezierPath(ovalIn: CGRect(x: x - 1.45, y: y - 1.45, width: 2.9, height: 2.9)).fill()
                }
            }
        } else if expanded {
            let arrow = NSBezierPath()
            arrow.move(to: CGPoint(x: 1.6, y: -4.6))
            arrow.line(to: CGPoint(x: -3, y: 0))
            arrow.line(to: CGPoint(x: 1.6, y: 4.6))
            arrow.lineWidth = 1.8
            arrow.lineCapStyle = .round
            arrow.lineJoinStyle = .round
            NSColor.labelColor.setStroke()
            arrow.stroke()
        } else {
            NSColor.black.withAlphaComponent(0.39).setFill()
            for y: CGFloat in [-5, 0, 5] {
                NSBezierPath(ovalIn: CGRect(x: stripe.midX - 1, y: y - 1, width: 2, height: 2)).fill()
            }
        }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { edge?.entered(sender) ?? [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { edge?.updated(sender) ?? [] }
    override func draggingExited(_ sender: NSDraggingInfo?) { edge?.ended(sender?.draggingSequenceNumber) }
    override func draggingEnded(_ sender: NSDraggingInfo) { edge?.ended(sender.draggingSequenceNumber) }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { !draggingUpdated(sender).isEmpty }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { edge?.perform(sender) ?? false }
}

struct QuickReceipt: View {
    @ObservedObject var model: Workspace
    @FocusState private var focused: Bool
    @State private var hovering = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let notice = model.notice {
                HStack(spacing: 7) {
                    Image(systemName: notice.error ? "exclamationmark.triangle" : "checkmark")
                        .foregroundStyle(notice.error ? Ink.warning : Ink.success)
                    Text(notice.text).layerText(14, .semibold).lineLimit(3)
                    Spacer(minLength: 0)
                    if notice.action != nil {
                        Pill(notice.actionLabel, style: .quiet, height: 28) { model.act(notice) }
                            .focused($focused)
                    }
                }
                if !notice.error, let card = model.quickCard, let file = card.image {
                    VStack(alignment: .leading, spacing: 7) {
                        Photo(file: file, paths: model.paths).frame(height: 138).clipShape(
                            RoundedRectangle(cornerRadius: 9))
                        Label(card.title, systemImage: "photo").layerText(13, .medium).lineLimit(1).padding(.horizontal, 5)
                            .padding(.bottom, 3)
                    }.padding(6).paper()
                }
            } else if model.importing != 0 {
                SavingBar(model: model)
            }
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ShellBackground())
        .onHover {
            hovering = $0
            model.pauseNotice($0 || focused)
        }
        .onChange(of: focused) { _, value in model.pauseNotice(value || hovering) }
        .onChange(of: model.notice?.id) { _, _ in if focused || hovering { model.pauseNotice(true) } }
    }
}
