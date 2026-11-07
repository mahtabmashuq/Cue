import AppKit
import SwiftUI

// MARK: - Video output view

/// The NSView libvlc renders into (passed to libvlc_media_player_set_nsobject).
final class VideoNSView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // Mouse handling is done by InteractionView on top; never swallow events here.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

struct VideoSurface: NSViewRepresentable {
    let engine: PlayerEngine

    func makeNSView(context: Context) -> VideoNSView {
        let view = VideoNSView()
        engine.attach(view: view)
        return view
    }

    func updateNSView(_ nsView: VideoNSView, context: Context) {}
}

// MARK: - Interaction layer (drag window, double-click, hover, drop, context menu)

final class InteractionView: NSView {
    var onMouseMoved: () -> Void = {}
    var onMouseExited: () -> Void = {}
    var onDoubleClick: () -> Void = {}
    var onDrop: ([URL]) -> Void = { _ in }
    var onDropTargeted: (Bool) -> Void = { _ in }
    var menuProvider: () -> NSMenu? = { nil }

    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL, .URL])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseMoved(with event: NSEvent) { onMouseMoved() }
    override func mouseEntered(with event: NSEvent) { onMouseMoved() }
    override func mouseExited(with event: NSEvent) { onMouseExited() }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick()
        } else if let window, !window.styleMask.contains(.fullScreen) {
            window.performDrag(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? { menuProvider() }

    // Drag and drop
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onDropTargeted(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { onDropTargeted(false) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDropTargeted(false)
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        onDrop(urls)
        return true
    }
}

struct InteractionLayer: NSViewRepresentable {
    var onMouseMoved: () -> Void
    var onMouseExited: () -> Void
    var onDoubleClick: () -> Void
    var onDrop: ([URL]) -> Void
    var onDropTargeted: (Bool) -> Void
    var menuProvider: () -> NSMenu?

    func makeNSView(context: Context) -> InteractionView {
        let v = InteractionView()
        update(v)
        return v
    }

    func updateNSView(_ nsView: InteractionView, context: Context) { update(nsView) }

    private func update(_ v: InteractionView) {
        v.onMouseMoved = onMouseMoved
        v.onMouseExited = onMouseExited
        v.onDoubleClick = onDoubleClick
        v.onDrop = onDrop
        v.onDropTargeted = onDropTargeted
        v.menuProvider = menuProvider
    }
}

// MARK: - Closure-backed NSMenuItem for the context menu

final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, checked: Bool = false, enabled: Bool = true, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
        state = checked ? .on : .off
        isEnabled = enabled
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func run() { handler() }
}

extension NSMenu {
    func submenu(_ title: String, items: [NSMenuItem]) {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu(title: title)
        sub.autoenablesItems = false
        items.forEach(sub.addItem)
        parent.submenu = sub
        parent.isEnabled = !items.isEmpty
        addItem(parent)
    }
}

// MARK: - Window access and QuickTime-style sizing

struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { if let w = v.window { onWindow(w) } }
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

@MainActor
enum WindowActions {
    static let mainID = "main-player"
    static let audioContentSize = CGSize(width: 500, height: 190)
    /// Identifies the last automatic fit (file + size) so it is applied only once.
    static var lastFitKey: String?

    static var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue == mainID }
    }

    static var isFullscreen: Bool { mainWindow?.styleMask.contains(.fullScreen) ?? false }

    static func toggleFullscreen() { mainWindow?.toggleFullScreen(nil) }

    static func exitFullscreen() { if isFullscreen { toggleFullscreen() } }

    /// Fades the traffic lights with the controls, like QuickTime.
    static func setTitlebarVisible(_ visible: Bool) {
        guard let w = mainWindow, !w.styleMask.contains(.fullScreen),
              let titlebar = w.standardWindowButton(.closeButton)?.superview else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = visible ? 0.15 : 0.35
            titlebar.animator().alphaValue = visible ? 1 : 0
        }
    }

    /// Sizes the window to the movie. `scale` nil means QuickTime's open behaviour:
    /// actual size, shrunk to fit the screen, never smaller than a usable minimum.
    static func fit(videoSize: CGSize, scale: CGFloat? = nil) {
        guard let w = mainWindow, !w.styleMask.contains(.fullScreen),
              videoSize.width > 0, videoSize.height > 0,
              let content = w.contentView else { return }
        let visible = (w.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let aspect = videoSize.width / videoSize.height

        var target = CGSize(width: videoSize.width * (scale ?? 1), height: videoSize.height * (scale ?? 1))
        let maxW = visible.width * (scale == nil ? 0.8 : 1), maxH = visible.height * (scale == nil ? 0.8 : 1)
        if target.width > maxW { target = CGSize(width: maxW, height: maxW / aspect) }
        if target.height > maxH { target = CGSize(width: maxH * aspect, height: maxH) }
        // Small movies open at a usable size, but the screen limit always wins (tall videos on a laptop).
        let minWidth: CGFloat = scale == nil ? 480 : 320
        if target.width < minWidth {
            let width = min(minWidth, maxH * aspect, maxW)
            if width > target.width { target = CGSize(width: width, height: width / aspect) }
        }

        w.contentAspectRatio = NSSize(width: videoSize.width, height: videoSize.height)
        setContentSize(target, of: w, content: content, visible: visible)
    }

    /// Compact controller-only window for audio files.
    static func fitAudio() {
        guard let w = mainWindow, !w.styleMask.contains(.fullScreen), let content = w.contentView else { return }
        let visible = (w.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        w.contentResizeIncrements = NSSize(width: 1, height: 1) // clears any aspect lock
        setContentSize(audioContentSize, of: w, content: content, visible: visible)
    }

    static func scale(by factor: CGFloat, videoSize: CGSize) {
        guard let w = mainWindow, let content = w.contentView, videoSize.width > 0 else { return }
        let current = content.frame.size
        fit(videoSize: videoSize, scale: (current.width * factor) / videoSize.width)
    }

    static func fitToScreen(videoSize: CGSize) {
        guard let w = mainWindow, videoSize.width > 0 else { return }
        let visible = (w.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let s = min(visible.width / videoSize.width, visible.height / videoSize.height)
        fit(videoSize: videoSize, scale: s)
    }

    private static func setContentSize(_ size: CGSize, of w: NSWindow, content: NSView, visible: NSRect) {
        // The player window uses a full-size content view, so the frame is the content. Measuring
        // the content view instead is unreliable before SwiftUI's first layout pass.
        let frameSize = w.styleMask.contains(.fullSizeContentView)
            ? size
            : w.frameRect(forContentRect: NSRect(origin: .zero, size: size)).size
        let newSize = CGSize(width: frameSize.width.rounded(), height: frameSize.height.rounded())
        var frame = NSRect(x: w.frame.midX - newSize.width / 2, y: w.frame.maxY - newSize.height,
                           width: newSize.width, height: newSize.height)
        // Keep the window on screen.
        frame.origin.x = min(max(frame.origin.x, visible.minX), visible.maxX - frame.width)
        frame.origin.y = min(max(frame.origin.y, visible.minY), visible.maxY - frame.height)
        w.setFrame(frame, display: true, animate: w.isVisible)

        // On a cold launch SwiftUI can restore the window's saved frame after this runs.
        // Re-check shortly and re-apply if our size was overridden.
        resizeGeneration += 1
        let generation = resizeGeneration
        for delay in [0.35, 1.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard generation == resizeGeneration, !w.styleMask.contains(.fullScreen),
                      abs(w.frame.width - newSize.width) > 1 || abs(w.frame.height - newSize.height) > 1 else { return }
                var f = frame
                f.origin.x = min(max(w.frame.midX - newSize.width / 2, visible.minX), visible.maxX - newSize.width)
                f.origin.y = min(max(w.frame.maxY - newSize.height, visible.minY), visible.maxY - newSize.height)
                w.setFrame(f, display: true, animate: false)
            }
        }
    }

    private static var resizeGeneration = 0
}

// MARK: - Native blur material

struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .withinWindow
        v.state = .active
        v.appearance = NSAppearance(named: .darkAqua)
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) { nsView.material = material }
}
