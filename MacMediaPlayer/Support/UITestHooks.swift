#if DEBUG
import AppKit
import SwiftUI

/// Debug-only self-test hooks. Inactive unless the app is launched with MMP_TEST_DIR set,
/// e.g. `open --env MMP_TEST_DIR=/some/dir -a "Cue"`. Commands arrive as
/// distributed notifications named "com.mahtabmashuq.MMP.test" whose object is the command:
///   snap <name>          PNG of every visible app window + a state dump
///   state <name>         state dump only (JSON)
///   menus <name>         main menu bar dump (titles, shortcuts, enabled)
///   ctxmenu <name>       right-click menu dump
///   key <code> <chars> [shift|option|command ...]   real key event through the app's event queue
///   mouse                synthetic mouse move over the player (reveals controls)
///   vsnap <name>         VLC frame capture incl. subtitles; teststyle / resetprefs: engine restart tests
///   settings <tab>       open Settings on general, playback, audio, subtitles, video or advanced
enum UITestHooks {
    private static var observer: Any?

    static func install() {
        guard let dir = ProcessInfo.processInfo.environment["MMP_TEST_DIR"] else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: .init("com.mahtabmashuq.MMP.test"), object: nil, queue: .main
        ) { note in
            guard let cmd = note.object as? String else { return }
            MainActor.assumeIsolated { run(cmd, dir: URL(fileURLWithPath: dir)) }
        }
    }

    @MainActor
    private static func run(_ cmd: String, dir: URL) {
        let parts = cmd.split(separator: " ").map(String.init)
        guard let verb = parts.first else { return }
        let name = parts.count > 1 ? parts[1] : "out"
        switch verb {
        case "snap":
            for (i, w) in NSApp.windows.enumerated() where w.isVisible {
                snapshot(w, to: dir.appendingPathComponent("\(name)-\(i)-\(w.identifier?.rawValue ?? "win").png"))
            }
            writeState(dir.appendingPathComponent("\(name).json"))
        case "state":
            writeState(dir.appendingPathComponent("\(name).json"))
        case "menus":
            var out = ""
            for item in NSApp.mainMenu?.items ?? [] { dump(item, depth: 0, into: &out) }
            try? out.write(to: dir.appendingPathComponent("\(name).txt"), atomically: true, encoding: .utf8)
        case "ctxmenu":
            let menu = ContextMenuBuilder.make(engine: PlayerEngine.shared, openWindow: { _ in })
            var out = ""
            for item in menu.items { dump(item, depth: 0, into: &out) }
            try? out.write(to: dir.appendingPathComponent("\(name).txt"), atomically: true, encoding: .utf8)
        case "key":
            guard parts.count >= 3, let code = UInt16(parts[1]), let w = WindowActions.mainWindow else { return }
            var flags: NSEvent.ModifierFlags = []
            for m in parts.dropFirst(3) {
                switch m {
                case "shift": flags.insert(.shift)
                case "option": flags.insert(.option)
                case "command": flags.insert(.command)
                default: break
                }
            }
            let chars = parts[2] == "space" ? " " : parts[2]
            _ = w
            // Same values the keyDown monitor extracts from a real NSEvent.
            _ = KeyRouter.handle(KeyPress(code: code, flags: flags.rawValue, chars: chars), assumeKeyWindow: true)
        case "settings":
            // settings <tab>: opens Cue > Settings on that tab.
            UserDefaults.standard.set(name, forKey: "settings.lastTab")
            // Trigger the real Cue > Settings... menu item (the Cmd-comma item in the app menu).
            if let appMenu = NSApp.mainMenu?.items.first?.submenu,
               let index = appMenu.items.firstIndex(where: { $0.keyEquivalent == "," }) {
                appMenu.performActionForItem(at: index)
            }
        case "vsnap":
            // vsnap <name>: VLC's own frame capture (includes rendered subtitles) into the test dir.
            let url = dir.appendingPathComponent("\(name)-video.png")
            _ = libvlc_video_take_snapshot(PlayerEngine.shared.player, 0, url.path, 0, 0)
        case "subon":
            // Turns on the first subtitle track, as choosing it from the Subtitles menu would.
            let e = PlayerEngine.shared
            if let t = e.subtitleTracks.first { e.select(track: t, type: libvlc_track_text) }
        case "teststyle":
            // teststyle: yellow bold subtitles on a medium box, applied via the real Restart Engine path.
            let prefs = Preferences.shared
            prefs.subtitleColor = 0xFFFF00
            prefs.subtitleBold = true
            prefs.subtitleBackground = 128
            PlayerEngine.shared.restartEngine()
        case "eqon":
            PlayerEngine.shared.loadEqualizerPreset(4)
        case "prefcolor":
            // Changes an engine setting without restarting, so Settings shows its Restart Engine bar.
            Preferences.shared.subtitleColor = 0xFFFF00
        case "hwoff":
            Preferences.shared.hardwareDecoding = false
            PlayerEngine.shared.restartEngine()
        case "resetprefs":
            Preferences.shared.resetToDefaults()
            PlayerEngine.shared.restartEngine()
        case "mouse":
            guard let w = WindowActions.mainWindow, let content = w.contentView else { return }
            let p = NSPoint(x: content.bounds.midX, y: content.bounds.midY)
            func find(_ v: NSView) -> InteractionView? {
                if let iv = v as? InteractionView { return iv }
                for s in v.subviews { if let f = find(s) { return f } }
                return nil
            }
            if let iv = find(content), let e = NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [],
                                                                  timestamp: ProcessInfo.processInfo.systemUptime,
                                                                  windowNumber: w.windowNumber, context: nil,
                                                                  eventNumber: 0, clickCount: 0, pressure: 0) {
                iv.mouseMoved(with: e)
            }
        default:
            break
        }
    }

    /// Debug only: records VLC's module-selection log lines (for example which video decoder
    /// was chosen) to MMP_TEST_DIR/vlc-modules.log, so engine settings can be verified.
    static func attachLog(to instance: OpaquePointer?) {
        guard let instance, ProcessInfo.processInfo.environment["MMP_TEST_DIR"] != nil else { return }
        libvlc_log_set(instance, { _, _, _, fmt, args in
            guard let fmt, let args, let dir = ProcessInfo.processInfo.environment["MMP_TEST_DIR"] else { return }
            var buffer = [CChar](repeating: 0, count: 1024)
            vsnprintf(&buffer, buffer.count, fmt, args)
            let line = String(cString: buffer)
            guard line.contains("decoder module") || line.contains("video output module") else { return }
            let url = URL(fileURLWithPath: dir).appendingPathComponent("vlc-modules.log")
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile(); h.write((line + "\n").data(using: .utf8)!); try? h.close()
            } else {
                try? (line + "\n").write(to: url, atomically: true, encoding: .utf8)
            }
        }, nil)
    }

    @MainActor
    private static func snapshot(_ w: NSWindow, to url: URL) {
        guard let frameView = w.contentView?.superview ?? w.contentView,
              let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) else { return }
        frameView.cacheDisplay(in: frameView.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    @MainActor
    private static func writeState(_ url: URL) {
        let e = PlayerEngine.shared
        let w = WindowActions.mainWindow
        let titlebarAlpha = w?.standardWindowButton(.closeButton)?.superview?.alphaValue ?? -1
        let state: [String: Any] = [
            "isPlaying": e.isPlaying, "hasMedia": e.hasMedia, "hasVideo": e.hasVideo,
            "isAudioOnly": e.isAudioOnly, "equalizerOn": e.equalizerEnabled, "equalizerPreset": e.equalizerPreset, "engineNeedsRestart": e.engineNeedsRestart, "timeMs": e.currentTimeMs, "lengthMs": e.lengthMs,
            "rate": e.rate, "shuttleSpeed": e.shuttleSpeed, "volume": e.volume, "muted": e.isMuted,
            "osd": e.osdMessage ?? "", "title": e.nowPlayingTitle, "loop": e.isLooping,
            "shuffle": e.shuffle, "audioDelayMs": e.audioDelayMs, "subtitleDelayMs": e.subtitleDelayMs,
            "audioTracks": e.audioTracks.map { "\($0.name)\($0.selected ? "*" : "")" },
            "subtitleTracks": e.subtitleTracks.map { "\($0.name)\($0.selected ? "*" : "")" },
            "videoSize": "\(Int(e.videoSize.width))x\(Int(e.videoSize.height))",
            "window": w.map { NSStringFromRect($0.frame) } ?? "none",
            "fullscreen": WindowActions.isFullscreen,
            "floating": w?.level == .floating,
            "keyWindowIsPlayer": NSApp.keyWindow === w,
            "appActive": NSApp.isActive,
            "titlebarAlpha": titlebarAlpha,
            "representedURL": w?.representedURL?.lastPathComponent ?? "",
        ]
        if let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url)
        }
    }

    @MainActor
    private static func dump(_ item: NSMenuItem, depth: Int, into out: inout String) {
        if item.isSeparatorItem { out += String(repeating: "  ", count: depth) + "----\n"; return }
        var line = String(repeating: "  ", count: depth) + item.title
        if !item.keyEquivalent.isEmpty {
            let m = item.keyEquivalentModifierMask
            let mods = (m.contains(.control) ? "⌃" : "") + (m.contains(.option) ? "⌥" : "")
                + (m.contains(.shift) ? "⇧" : "") + (m.contains(.command) ? "⌘" : "")
            line += "   [\(mods)\(item.keyEquivalent)]"
        }
        if item.state == .on { line += "   ✓" }
        if !item.isEnabled { line += "   (disabled)" }
        out += line + "\n"
        // Let SwiftUI populate the submenu before reading it.
        if let sub = item.submenu {
            sub.update()
            for child in sub.items { dump(child, depth: depth + 1, into: &out) }
        }
    }
}
#endif
