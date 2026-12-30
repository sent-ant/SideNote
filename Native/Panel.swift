import AppKit
import WebKit

enum Edge: String { case free, left, right }

final class PaperWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    var edge = Edge.free
    var pointerLocation: () -> NSPoint = { NSEvent.mouseLocation }
    static let snapDistance: CGFloat = 36
    static let headerInset: CGFloat = 158  // 12 pt padding and 146 pt of controls on each side
    var onMoveFinished: ((Bool) -> Void)?
    var onPlaneClick: (() -> Void)?
    var moving = false
    var compact = false
    private var initial: (point: NSPoint, rect: NSRect, sides: Set<NSRectEdge>)?
    var dragging: Bool { initial != nil }

    func nearestScreen(to point: NSPoint) -> NSScreen {
        return NSScreen.screens.first { $0.frame.contains(point) } ?? screen ?? NSScreen.main!
    }

    static func bounded(_ rect: NSRect, by area: NSRect, edge: Edge) -> NSRect {
        var result = rect
        result.size.width = min(area.width, max(348, result.width))
        result.size.height = min(area.height, max(330, result.height))
        result.origin.x = min(area.maxX - result.width, max(area.minX, result.minX))
        result.origin.y = min(area.maxY - result.height, max(area.minY, result.minY))
        if edge == .left { result.origin.x = area.minX }
        if edge == .right { result.origin.x = area.maxX - result.width }
        return result
    }

    static func snap(_ rect: NSRect, in area: NSRect) -> Edge {
        if rect.minX <= area.minX + snapDistance { return .left }
        if rect.maxX >= area.maxX - snapDistance { return .right }
        return .free
    }

    private func begin(_ p: NSPoint) -> Bool {
        var sides: Set<NSRectEdge> = []
        if p.x < 5 && edge != .left { sides.insert(.minX) }
        if p.x > frame.width - 5 && edge != .right { sides.insert(.maxX) }
        if p.y < 5 { sides.insert(.minY) }
        if p.y > frame.height - 5 { sides.insert(.maxY) }
        if p.y < 15 && p.x > frame.width - 15 && edge != .right { sides = [.minY, .maxX] }
        let header = p.y > frame.height - 53 && p.x >= Self.headerInset && p.x < frame.width - Self.headerInset
        guard header || !sides.isEmpty else { return false }
        initial = (pointerLocation(), frame, sides)
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            if compact || moving { onPlaneClick?(); return }
            if begin(event.locationInWindow) { return }
        }
        guard let anchor = initial else { super.sendEvent(event); return }
        let point = pointerLocation()
        let area = nearestScreen(to: point).visibleFrame
        if event.type == .leftMouseDragged {
            let dx = point.x - anchor.point.x, dy = point.y - anchor.point.y
            let start = anchor.rect
            let sides = anchor.sides
            var rect = start
            if sides.isEmpty {
                rect.origin.x += dx
                rect.origin.y += dy
            } else {
                if sides.contains(.minX) { rect.origin.x = max(area.minX, min(start.maxX - 348, start.minX + dx)); rect.size.width = start.maxX - rect.minX }
                if sides.contains(.maxX) { rect.size.width = max(348, min(area.maxX - start.minX, start.width + dx)) }
                if sides.contains(.minY) { rect.origin.y = max(area.minY, min(start.maxY - 330, start.minY + dy)); rect.size.height = start.maxY - rect.minY }
                if sides.contains(.maxY) { rect.size.height = max(330, min(area.maxY - start.minY, start.height + dy)) }
            }
            setFrame(rect, display: true)
        } else if event.type == .leftMouseUp {
            initial = nil
            if anchor.sides.isEmpty {
                edge = event.modifierFlags.contains(.option) ? .free : Self.snap(frame, in: area)
            } else if edge == .free && !event.modifierFlags.contains(.option) {
                let side = Self.snap(frame, in: area)
                if (side == .left && anchor.sides.contains(.minX)) || (side == .right && anchor.sides.contains(.maxX)) {
                    edge = side
                }
            }
            setFrame(Self.bounded(frame, by: area, edge: edge), display: true)
            let moved = hypot(point.x - anchor.point.x, point.y - anchor.point.y) > 3
            onMoveFinished?(moved && anchor.sides.isEmpty && edge != .free)
        } else { super.sendEvent(event) }
    }
}

// Clip the web page to the parked plane without resizing the editor. A tiny
// web viewport would rewrap text, reset scroll offsets and flash on expansion.
final class PaperSurface: NSView {
    var parkedPageFrame: NSRect?
    override func resizeSubviews(withOldSize oldSize: NSSize) {
        subviews.first?.frame = parkedPageFrame ?? bounds
    }
}

final class PaperView: WKWebView {
    var filesDropped: (([URL], NSPoint) -> Void)?
    var hoverChanged: ((Bool) -> Void)?
    var tracking: NSTrackingArea?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(tracking!)
    }
    override func mouseEntered(with event: NSEvent) {
        if event.trackingArea === tracking { hoverChanged?(true) }
        super.mouseEntered(with: event)
    }
    override func mouseExited(with event: NSEvent) {
        if event.trackingArea === tracking { hoverChanged?(false) }
        super.mouseExited(with: event)
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        if let window, !window.frame.contains(NSEvent.mouseLocation) { hoverChanged?(false) }
        super.draggingExited(sender)
    }

    static func files(_ pasteboard: NSPasteboard) -> [URL] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return urls ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if !Self.files(sender.draggingPasteboard).isEmpty { hoverChanged?(true); return .copy }
        return super.draggingEntered(sender)
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if !Self.files(sender.draggingPasteboard).isEmpty { return .copy }
        return super.draggingUpdated(sender)
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        !Self.files(sender.draggingPasteboard).isEmpty || super.prepareForDragOperation(sender)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = Self.files(sender.draggingPasteboard)
        if urls.isEmpty { return super.performDragOperation(sender) }
        filesDropped?(urls, convert(sender.draggingLocation, from: nil))
        return true
    }
}
