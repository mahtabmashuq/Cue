import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        UITestHooks.install()
        #endif
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Local monitors run on the main thread; pass only plain values across.
            let key = KeyPress(code: event.keyCode, flags: event.modifierFlags.rawValue,
                               chars: event.charactersIgnoringModifiers)
            return MainActor.assumeIsolated { KeyRouter.handle(key) } ? nil : event
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { PlayerEngine.shared.persistState() }
    }

    /// Finder "Open With", drag onto the Dock icon, `open -a`.
    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            PlayerEngine.shared.open(urls: OpenPanels.expand(urls))
        }
    }
}

// MARK: - Single-key shortcuts (QuickTime + VLC)

/// Bare keys (Space, arrows, J/K/L...) are handled here rather than as menu shortcuts, so they
/// only act on the player window and never steal keystrokes from text fields or the playlist.
struct KeyPress: Sendable {
    let code: UInt16
    let flags: UInt
    let chars: String?
}

@MainActor
enum KeyRouter {
    /// `assumeKeyWindow` is only used by the Debug self-test, where the app may not be frontmost.
    static func handle(_ event: KeyPress, assumeKeyWindow: Bool = false) -> Bool {
        guard let window = assumeKeyWindow ? WindowActions.mainWindow : NSApp.keyWindow,
              window.identifier?.rawValue == WindowActions.mainID,
              window.attachedSheet == nil,
              !(window.firstResponder is NSText) else { return false }

        let mods = NSEvent.ModifierFlags(rawValue: event.flags).intersection([.command, .control, .option, .shift])
        if mods.contains(.command) || mods.contains(.control) { return false }
        let option = mods.contains(.option), shift = mods.contains(.shift)
        let engine = PlayerEngine.shared

        switch event.code {
        case 49: engine.togglePlayPause(); return true                      // Space
        case 123:                                                              // Left
            if option { engine.goToStart() } else if shift { engine.jump(bySeconds: -3) } else { engine.arrow(forward: false) }
            return true
        case 124:                                                              // Right
            if option { engine.goToEnd() } else if shift { engine.jump(bySeconds: 3) } else { engine.arrow(forward: true) }
            return true
        case 126: engine.changeVolume(by: 5); return true                    // Up
        case 125: engine.changeVolume(by: -5); return true                   // Down
        case 53:                                                               // Escape
            if WindowActions.isFullscreen { WindowActions.exitFullscreen(); return true }
            return false
        default: break
        }

        guard let chars = event.chars?.lowercased(), chars.count == 1 else { return false }
        switch (chars, option) {
        case ("j", false): engine.shuttleBackward()
        case ("k", false): engine.shuttleStop()
        case ("l", false): engine.shuttlePlayOrForward()
        case ("k", true): engine.adjustAudioDelay(-50)
        case ("l", true): engine.adjustAudioDelay(50)
        case ("h", true): engine.adjustSubtitleDelay(-50)
        case ("j", true): engine.adjustSubtitleDelay(50)
        case ("f", false): if engine.hasVideo { WindowActions.toggleFullscreen() }
        case ("m", false): engine.toggleMute()
        case ("e", false): shift ? engine.previousFrame() : engine.nextFrame()
        case ("+", false): engine.faster()
        case ("=", false): engine.setRateWithOSD(1)
        case ("-", false): engine.slower()
        case ("]", false): engine.fineFaster()
        case ("[", false): engine.fineSlower()
        case ("z", false):
            engine.shuffle.toggle()
            engine.flash(engine.shuffle ? "Shuffle On" : "Shuffle Off")
        default: return false
        }
        return true
    }
}

// MARK: - App

@main
struct MacMediaPlayerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var engine = PlayerEngine.shared

    var body: some Scene {
        Window("Cue", id: "main") {
            ContentView()
                .environmentObject(engine)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 720, height: 405)
        .windowResizability(.contentMinSize)
        .commands { PlayerCommands(engine: engine) }

        Settings {
            SettingsView()
                .environmentObject(engine)
                .environmentObject(Preferences.shared)
        }

        Window("Playlist", id: "playlist") {
            PlaylistView().environmentObject(engine).frame(minWidth: 280, minHeight: 300)
        }
        .defaultSize(width: 320, height: 460)
        .commandsRemoved()

        Window("Equalizer", id: "equalizer") {
            EqualizerPanel().environmentObject(engine)
        }
        .windowResizability(.contentSize)
        .commandsRemoved()

        Window("Video Effects", id: "video-effects") {
            VideoEffectsPanel().environmentObject(engine)
        }
        .windowResizability(.contentSize)
        .commandsRemoved()

        Window("Track Synchronization", id: "sync") {
            SyncPanel().environmentObject(engine)
        }
        .windowResizability(.contentSize)
        .commandsRemoved()

        Window("Movie Inspector", id: "media-info") {
            MediaInfoPanel().environmentObject(engine)
        }
        .commandsRemoved()
    }
}

// MARK: - Menu bar
// QuickTime's File / Edit / View layout, plus VLC's Playback, Audio, Video and Subtitles menus.
// Single-key shortcuts are listed in the item titles and handled by KeyRouter.

struct PlayerCommands: Commands {
    @ObservedObject var engine: PlayerEngine
    @ObservedObject var prefs = Preferences.shared
    @Environment(\.openWindow) private var openWindow

    private var longSkipLabel: String {
        Preferences.longSkipChoices.first { $0.0 == prefs.longSkipSeconds }?.1 ?? "\(prefs.longSkipSeconds) s"
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open File…") { OpenPanels.openFiles(engine) }
                .keyboardShortcut("o")
            Button("Open Location…") { engine.showOpenURLSheet = true }
                .keyboardShortcut("l")
            Menu("Open Recent") {
                ForEach(engine.recentURLs, id: \.self) { url in
                    Button(url.isFileURL ? url.lastPathComponent : url.absoluteString) { engine.open(urls: [url]) }
                }
                Divider()
                Button("Clear Menu") { engine.clearRecent() }
            }
            Divider()
            Button("Add to Playlist…") { OpenPanels.addFiles(engine) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Button("Add Subtitle File…") { OpenPanels.openSubtitle(engine) }
                .keyboardShortcut("o", modifiers: [.command, .option])
            Button("Add Audio Track…") { OpenPanels.openAudioTrack(engine) }
        }

        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Copy Frame") { engine.copyFrameToPasteboard() }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(!engine.hasVideo)
        }

        CommandGroup(replacing: .toolbar) {
            Button("Actual Size") { WindowActions.fit(videoSize: engine.videoSize, scale: 1) }
                .keyboardShortcut("1")
                .disabled(!engine.hasVideo)
            Button("Fit to Screen") { WindowActions.fitToScreen(videoSize: engine.videoSize) }
                .keyboardShortcut("3")
                .disabled(!engine.hasVideo)
            Button("Increase Size") { WindowActions.scale(by: 1.25, videoSize: engine.videoSize) }
                .keyboardShortcut("=")
                .disabled(!engine.hasVideo)
            Button("Decrease Size") { WindowActions.scale(by: 0.8, videoSize: engine.videoSize) }
                .keyboardShortcut("-")
                .disabled(!engine.hasVideo)
            Divider()
            Toggle("Float on Top", isOn: $engine.floatOnTop)
                .keyboardShortcut("t", modifiers: [.command, .option])
            Toggle("Loop", isOn: Binding(get: { engine.isLooping }, set: { engine.isLooping = $0 }))
                .keyboardShortcut("l", modifiers: [.command, .option])
            Divider()
            Button("Full Screen   F") { WindowActions.toggleFullscreen() }
                .disabled(!engine.hasVideo)
            Divider()
        }

        CommandMenu("Playback") {
            Button(engine.isPlaying ? "Pause   Space" : "Play   Space") { engine.togglePlayPause() }
            Button("Stop") { engine.stop() }
                .keyboardShortcut(".")
            Divider()
            Button("Rewind   J") { engine.shuttleBackward() }
            Button("Pause Scanning   K") { engine.shuttleStop() }
            Button("Fast Forward   L") { engine.shuttleForward() }
            Divider()
            Button("Go to Beginning   ⌥←") { engine.goToStart() }
            Button("Go to End   ⌥→") { engine.goToEnd() }
            Button("Jump Back \(prefs.skipSeconds) s   ←") { engine.jump(bySeconds: -prefs.skipSeconds) }
            Button("Jump Forward \(prefs.skipSeconds) s   →") { engine.jump(bySeconds: prefs.skipSeconds) }
            Button("Jump Back \(longSkipLabel)") { engine.jump(bySeconds: -prefs.longSkipSeconds) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Button("Jump Forward \(longSkipLabel)") { engine.jump(bySeconds: prefs.longSkipSeconds) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            Button("Next Frame   E") { engine.nextFrame() }
            Button("Previous Frame   ⇧E") { engine.previousFrame() }
            Divider()
            Button("Previous Item") { engine.previous() }
                .keyboardShortcut(.leftArrow, modifiers: .command)
            Button("Next Item") { engine.next() }
                .keyboardShortcut(.rightArrow, modifiers: .command)
            Divider()
            Menu("Speed") {
                ForEach(PlayerEngine.speedPresets, id: \.self) { r in
                    Toggle(r == 1 ? "Normal   =" : SpeedFormat.string(r),
                           isOn: Binding(get: { abs(engine.rate - r) < 0.01 }, set: { _ in engine.setRateWithOSD(r) }))
                }
                Divider()
                Button("Faster   +") { engine.faster() }
                Button("Slower   −") { engine.slower() }
                Button("Faster (fine)   ]") { engine.fineFaster() }
                Button("Slower (fine)   [") { engine.fineSlower() }
            }
            if engine.titleCount > 1 {
                Menu("Title") {
                    ForEach(0..<engine.titleCount, id: \.self) { t in
                        Toggle("Title \(t + 1)", isOn: Binding(get: { engine.currentTitle == t }, set: { _ in engine.setTitle(t) }))
                    }
                }
            }
            Menu("Chapter") {
                Button("Next Chapter") { engine.nextChapter() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Previous Chapter") { engine.previousChapter() }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                if engine.chapterCount > 0 {
                    Divider()
                    ForEach(0..<engine.chapterCount, id: \.self) { c in
                        Toggle("Chapter \(c + 1)", isOn: Binding(get: { engine.currentChapter == c }, set: { _ in engine.setChapter(c) }))
                    }
                }
            }
            Divider()
            Toggle("Shuffle   Z", isOn: $engine.shuffle)
            Picker("Repeat", selection: $engine.repeatMode) {
                ForEach(RepeatMode.allCases) { Text($0.rawValue).tag($0) }
            }
            Divider()
            Button(engine.isRecording ? "Stop Recording" : "Record") { engine.toggleRecording() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
        }

        CommandMenu("Audio") {
            Button("Increase Volume   ↑") { engine.changeVolume(by: 5) }
            Button("Decrease Volume   ↓") { engine.changeVolume(by: -5) }
            Toggle("Mute   M", isOn: Binding(get: { engine.isMuted }, set: { _ in engine.toggleMute() }))
            Divider()
            Menu("Audio Track") {
                Toggle("Disable", isOn: Binding(
                    get: { !engine.audioTracks.contains { $0.selected } },
                    set: { _ in engine.select(track: nil, type: libvlc_track_audio) }))
                ForEach(engine.audioTracks) { t in
                    Toggle(t.name, isOn: Binding(get: { t.selected }, set: { _ in engine.select(track: t, type: libvlc_track_audio) }))
                }
            }
            Picker("Stereo Mode", selection: $engine.stereoMode) {
                ForEach(PlayerEngine.stereoOptions, id: \.0) { Text($0.1).tag($0.0) }
            }
            Divider()
            Button("Audio Delay +50 ms   ⌥L") { engine.adjustAudioDelay(50) }
            Button("Audio Delay −50 ms   ⌥K") { engine.adjustAudioDelay(-50) }
            Divider()
            Button("Equalizer…") { openWindow(id: "equalizer") }
                .keyboardShortcut("e", modifiers: [.command, .shift])
        }

        CommandMenu("Video") {
            Menu("Video Track") {
                Toggle("Disable", isOn: Binding(
                    get: { !engine.videoTracks.contains { $0.selected } },
                    set: { _ in engine.select(track: nil, type: libvlc_track_video) }))
                ForEach(engine.videoTracks) { t in
                    Toggle(t.name, isOn: Binding(get: { t.selected }, set: { _ in engine.select(track: t, type: libvlc_track_video) }))
                }
            }
            Picker("Aspect Ratio", selection: $engine.aspectRatio) {
                ForEach(PlayerEngine.aspectOptions) { Text($0.label).tag($0.id) }
            }
            Picker("Crop", selection: $engine.cropRatio) {
                ForEach(PlayerEngine.cropOptions) { Text($0.label).tag($0.id) }
            }
            Picker("Zoom", selection: $engine.zoom) {
                ForEach(PlayerEngine.zoomOptions) { Text($0.label).tag($0.id) }
            }
            Picker("Deinterlace", selection: $engine.deinterlace) {
                ForEach(PlayerEngine.deinterlaceOptions) { Text($0.label).tag($0.id) }
            }
            Divider()
            Button("Take Snapshot") {
                if let url = engine.takeSnapshot() { engine.flash("Saved \(url.lastPathComponent)") }
            }
            .keyboardShortcut("s", modifiers: [.command, .option])
            .disabled(!engine.hasVideo)
            Button("Video Effects…") { openWindow(id: "video-effects") }
                .keyboardShortcut("e", modifiers: [.command, .option])
        }

        CommandMenu("Subtitles") {
            Button("Add Subtitle File…") { OpenPanels.openSubtitle(engine) }
            Menu("Subtitle Track") {
                Toggle("Disable", isOn: Binding(
                    get: { !engine.subtitleTracks.contains { $0.selected } },
                    set: { _ in engine.select(track: nil, type: libvlc_track_text) }))
                ForEach(engine.subtitleTracks) { t in
                    Toggle(t.name, isOn: Binding(get: { t.selected }, set: { _ in engine.select(track: t, type: libvlc_track_text) }))
                }
            }
            Divider()
            Button("Subtitle Delay +50 ms   ⌥J") { engine.adjustSubtitleDelay(50) }
            Button("Subtitle Delay −50 ms   ⌥H") { engine.adjustSubtitleDelay(-50) }
            Button("Bigger Text") { engine.subtitleScale = min(engine.subtitleScale + 0.1, 5) }
            Button("Smaller Text") { engine.subtitleScale = max(engine.subtitleScale - 0.1, 0.1) }
            Divider()
            Button("Track Synchronization…") { openWindow(id: "sync") }
                .keyboardShortcut("s", modifiers: [.command, .shift])
        }

        CommandGroup(before: .windowList) {
            Button("Movie Inspector") { openWindow(id: "media-info") }
                .keyboardShortcut("i")
            Button("Playlist") { openWindow(id: "playlist") }
                .keyboardShortcut("p", modifiers: [.command, .option])
            Button("Equalizer") { openWindow(id: "equalizer") }
            Button("Video Effects") { openWindow(id: "video-effects") }
            Button("Track Synchronization") { openWindow(id: "sync") }
            Divider()
        }

        // No sidebar and no help book: remove the empty items SwiftUI adds by default.
        CommandGroup(replacing: .sidebar) {}
        CommandGroup(replacing: .help) {}
    }
}
