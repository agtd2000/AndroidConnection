import AppKit
import SwiftUI
import CoreVideo

final class MirrorPlayerView: NSView {
    var onTap: ((CGPoint) -> Void)?
    var onSwipe: ((CGPoint, CGPoint) -> Void)?
    var onKeyDown: ((NSEvent) -> Void)?
    var onScroll: ((CGFloat) -> Void)?
    /// Right / middle buttons report a gesture when released: the flag marks
    /// a long press (hold >= threshold) and the interval is the held seconds.
    var onRightGesture: ((CGPoint?, Bool, TimeInterval) -> Void)?
    var onMiddleGesture: ((CGPoint?, Bool, TimeInterval) -> Void)?
    var onFourthClick: ((CGPoint?) -> Void)?
    var onFifthClick: ((CGPoint?) -> Void)?

    private struct HeldPress {
        let point: CGPoint?
        let start: TimeInterval
    }

    static let longPressThreshold: TimeInterval = 0.5

    private(set) var videoSize: CGSize = .zero
    private var pressPoint: CGPoint?
    private var heldRight: HeldPress?
    private var heldMiddle: HeldPress?
    private var scrollAccumulator: CGFloat = 0
    private var mouseMonitor: Any?
    private var keyMonitor: Any?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // Keep the video layer transparent outside the letterboxed image.
        // The surrounding SwiftUI stage owns the background, so portrait
        // streams no longer show black pillar bars.
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.contentsGravity = .resizeAspect
        layer?.magnificationFilter = .linear
        layer?.minificationFilter = .linear
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        removeEventMonitors()
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeEventMonitors()
        guard window != nil else { return }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.rightMouseDown, .otherMouseDown, .rightMouseUp, .otherMouseUp]
        ) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            switch event.type {
            case .rightMouseDown:
                let point = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(point) else { return event }
                self.window?.makeFirstResponder(self)
                self.heldRight = HeldPress(point: self.normalized(point), start: Self.now())
                return nil
            case .rightMouseUp:
                guard let held = self.heldRight else { return event }
                self.heldRight = nil
                self.finishGesture(held: held, handler: self.onRightGesture)
                return nil
            case .otherMouseDown:
                let point = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(point) else { return event }
                self.window?.makeFirstResponder(self)
                switch event.buttonNumber {
                case 2:
                    self.heldMiddle = HeldPress(point: self.normalized(point), start: Self.now())
                    return nil
                case 3:
                    self.onFourthClick?(self.normalized(point))
                    return nil
                case 4:
                    self.onFifthClick?(self.normalized(point))
                    return nil
                default:
                    return event
                }
            case .otherMouseUp:
                guard event.buttonNumber == 2, let held = self.heldMiddle else { return event }
                self.heldMiddle = nil
                self.finishGesture(held: held, handler: self.onMiddleGesture)
                return nil
            default:
                return event
            }
        }

        // Arrow keys must keep working after clicking a phone app icon: the
        // SwiftUI hierarchy can move first-responder status to another view,
        // and Android apps frequently do not handle DPAD focus themselves.
        // Catch only the four arrow keys at window level; leave text editors
        // (including the mirror's text input field) untouched.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  event.window === self.window,
                  self.window?.isKeyWindow == true else { return event }
            guard [123, 124, 125, 126].contains(event.keyCode) else { return event }
            let responder = self.window?.firstResponder
            if responder is NSTextView || responder is NSTextField {
                return event
            }
            self.onKeyDown?(event)
            return nil
        }
    }

    private func removeEventMonitors() {
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        heldRight = nil
        heldMiddle = nil
    }

    private func finishGesture(
        held: HeldPress,
        handler: ((CGPoint?, Bool, TimeInterval) -> Void)?
    ) {
        // NSEvent.timestamp is 0 for synthetic events, so measure against the
        // system clock at delivery; input dispatch latency is only a few ms.
        let duration = max(0, Self.now() - held.start)
        handler?(held.point, duration >= Self.longPressThreshold, duration)
    }

    private static func now() -> TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }

    func display(_ pixelBuffer: CVPixelBuffer, size: CGSize) {
        videoSize = size
        layer?.contents = pixelBuffer
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    func clear() {
        videoSize = .zero
        layer?.contents = nil
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        pressPoint = convert(event.locationInWindow, from: nil)
    }

    override func mouseUp(with event: NSEvent) {
        guard let start = pressPoint else { return }
        let end = convert(event.locationInWindow, from: nil)
        pressPoint = nil

        let distance = hypot(end.x - start.x, end.y - start.y)
        if distance < 9 {
            if let point = normalized(start) {
                onTap?(point)
            }
        } else if let from = normalized(start), let to = normalized(end) {
            onSwipe?(from, to)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        // Normally the local monitor consumes this event; the override keeps
        // gesture tracking correct if the monitor is unavailable.
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        heldRight = HeldPress(point: normalized(point), start: Self.now())
    }

    override func rightMouseUp(with event: NSEvent) {
        guard let held = heldRight else { return }
        heldRight = nil
        finishGesture(held: held, handler: onRightGesture)
    }

    override func otherMouseDown(with event: NSEvent) {
        switch event.buttonNumber {
        case 2:
            window?.makeFirstResponder(self)
            let point = convert(event.locationInWindow, from: nil)
            heldMiddle = HeldPress(point: normalized(point), start: Self.now())
        case 3:
            window?.makeFirstResponder(self)
            let point = convert(event.locationInWindow, from: nil)
            onFourthClick?(normalized(point))
        case 4:
            window?.makeFirstResponder(self)
            let point = convert(event.locationInWindow, from: nil)
            onFifthClick?(normalized(point))
        default:
            super.otherMouseDown(with: event)
        }
    }

    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2, let held = heldMiddle else {
            super.otherMouseUp(with: event)
            return
        }
        heldMiddle = nil
        finishGesture(held: held, handler: onMiddleGesture)
    }

    override func scrollWheel(with event: NSEvent) {
        scrollAccumulator += event.scrollingDeltaY
        if abs(scrollAccumulator) > 40 {
            onScroll?(scrollAccumulator > 0 ? 1 : -1)
            scrollAccumulator = 0
        }
    }

    override func keyDown(with event: NSEvent) {
        onKeyDown?(event)
    }

    private func normalized(_ point: CGPoint) -> CGPoint? {
        guard videoSize.width > 0, videoSize.height > 0,
              bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = min(bounds.width / videoSize.width, bounds.height / videoSize.height)
        let drawnWidth = videoSize.width * scale
        let drawnHeight = videoSize.height * scale
        let originX = (bounds.width - drawnWidth) / 2
        let originY = (bounds.height - drawnHeight) / 2
        let x = (point.x - originX) / drawnWidth
        let y = (point.y - originY) / drawnHeight
        guard x >= 0, x <= 1, y >= 0, y <= 1 else { return nil }
        return CGPoint(x: x, y: y)
    }
}

@MainActor
struct MirrorPlayerRepresentable: NSViewRepresentable {
    let session: MirrorSession

    func makeNSView(context: Context) -> MirrorPlayerView {
        let view = MirrorPlayerView()
        session.attach(view)
        return view
    }

    func updateNSView(_ nsView: MirrorPlayerView, context: Context) {
        session.attach(nsView)
    }
}
