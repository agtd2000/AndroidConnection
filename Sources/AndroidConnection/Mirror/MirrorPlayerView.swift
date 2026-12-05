import AppKit
import SwiftUI
import CoreVideo

final class MirrorPlayerView: NSView {
    var onTap: ((CGPoint) -> Void)?
    var onSwipe: ((CGPoint, CGPoint) -> Void)?
    var onKeyDown: ((NSEvent) -> Void)?
    var onScroll: ((CGFloat) -> Void)?
    var onRightClick: ((CGPoint?) -> Void)?
    var onMiddleClick: ((CGPoint?) -> Void)?
    var onFourthClick: ((CGPoint?) -> Void)?
    var onFifthClick: ((CGPoint?) -> Void)?

    private(set) var videoSize: CGSize = .zero
    private var pressPoint: CGPoint?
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
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            let point = self.convert(event.locationInWindow, from: nil)
            guard self.bounds.contains(point) else { return event }

            let normalizedPoint = self.normalized(point)
            if event.type == .rightMouseDown {
                self.window?.makeFirstResponder(self)
                self.onRightClick?(normalizedPoint)
                return nil
            }
            if event.type == .otherMouseDown {
                self.window?.makeFirstResponder(self)
                switch event.buttonNumber {
                case 2:
                    self.onMiddleClick?(normalizedPoint)
                    return nil
                case 3:
                    self.onFourthClick?(normalizedPoint)
                    return nil
                case 4:
                    self.onFifthClick?(normalizedPoint)
                    return nil
                default:
                    return event
                }
            }
            return event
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
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        onRightClick?(normalized(point))
    }

    override func otherMouseDown(with event: NSEvent) {
        guard (2...4).contains(event.buttonNumber) else {
            super.otherMouseDown(with: event)
            return
        }
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        let normalizedPoint = normalized(point)
        switch event.buttonNumber {
        case 2: onMiddleClick?(normalizedPoint)
        case 3: onFourthClick?(normalizedPoint)
        case 4: onFifthClick?(normalizedPoint)
        default: break
        }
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
