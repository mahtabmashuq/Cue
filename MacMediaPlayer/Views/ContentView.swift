import AppKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var engine: PlayerEngine
    @Environment(\.openWindow) private var openWindow

    @State private var chromeVisible = true
    @State private var hudInteracting = false
    @State private var hideWork: DispatchWorkItem?
    @State private var isDropTarget = false
    @State private var audioMode = false
    @State private var hudOffset: CGSize = .zero
    @GestureState private var hudDrag: CGSize = .zero

    private var showsVideo: Bool { engine.hasVideo && !audioMode }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black

                VideoSurface(engine: engine)
                    .opacity(showsVideo ? 1 : 0)

                InteractionLayer(
                    onMouseMoved: revealChrome,
                    onMouseExited: { if shouldAutoHide && !hudInteracting { hideChrome() } },
                    onDoubleClick: { if showsVideo { WindowActions.toggleFullscreen() } },
                    onDrop: handleDrop,
                    onDropTargeted: { isDropTarget = $0 },
                    menuProvider: { ContextMenuBuilder.make(engine: engine, openWindow: { openWindow(id: $0) }) }
                )

                if audioMode && engine.hasMedia {
                    audioLayout
                } else if !engine.hasMedia && engine.currentURL == nil {
                    emptyState
                }

                if showsVideo || (engine.currentURL != nil && !audioMode) {
                    titleOverlay
                        .opacity((chromeVisible || !showsVideo) && !WindowActions.isFullscreen ? 1 : 0)
                        .allowsHitTesting(false)
                }

                overlays

                if engine.hasMedia || engine.currentURL != nil {
                    hud(in: geo.size)
                }

                if isDropTarget {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                        .padding(6)
                        .allowsHitTesting(false)
                }
            }
        }
        .ignoresSafeArea()
        .frame(minWidth: 320, minHeight: 120)
        .background(WindowAccessor(onWindow: configure))
        .navigationTitle(windowTitle)
        .sheet(isPresented: $engine.showOpenURLSheet) { OpenURLSheet() }
        .onAppear {
            // Media may already be open if the app was launched by opening a file.
            if engine.isAudioOnly { enterAudioMode() } else if engine.videoSize != .zero { fitVideo(engine.videoSize) }
            updateRepresentedURL()
        }
        .onChange(of: engine.videoSize) { _, size in
            if size != .zero { fitVideo(size) }
        }
        .onChange(of: engine.isAudioOnly) { _, audio in
            if audio { enterAudioMode() }
        }
        .onChange(of: engine.currentURL) { _, _ in
            hudOffset = .zero
            revealChrome()
            updateRepresentedURL()
        }
        .onChange(of: engine.isPlaying) { _, playing in
            if playing { scheduleHide() } else { revealChrome() }
        }
        .onChange(of: chromeVisible) { _, visible in
            WindowActions.setTitlebarVisible(visible || !showsVideo)
        }
        .onChange(of: hudInteracting) { _, interacting in
            if interacting { revealChrome() } else { scheduleHide() }
        }
    }

    // MARK: Layers

    private var titleOverlay: some View {
        VStack {
            ZStack(alignment: .top) {
                LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 56)
                Text(windowTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 80)
                    .padding(.top, 7)
            }
            Spacer()
        }
        .animation(.easeInOut(duration: 0.25), value: chromeVisible)
    }

    private var audioLayout: some View {
        VStack(spacing: 0) {
            Text(windowTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .padding(.horizontal, 80)
                .padding(.top, 7)
            Spacer()
        }
        // Fill the whole window; without this the background only spans the title's width.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            LinearGradient(colors: [Color(white: 0.16), Color(white: 0.08)], startPoint: .top, endPoint: .bottom)
        )
        .allowsHitTesting(false)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "play.rectangle.fill")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(.white.opacity(0.35))
            Text("Drop a movie, song, folder or disc here")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
            HStack(spacing: 10) {
                Button("Open File…") { OpenPanels.openFiles(engine) }
                Button("Open Location…") { engine.showOpenURLSheet = true }
            }
            .controlSize(.large)
            if let err = engine.errorMessage {
                Text(err).font(.callout).foregroundStyle(.red)
            }
        }
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var overlays: some View {
        VStack(spacing: 10) {
            if let msg = engine.osdMessage {
                OSDBadge(text: msg).transition(.opacity)
            }
            if let err = engine.errorMessage, engine.hasMedia || engine.currentURL != nil {
                OSDBadge(text: err)
            }
            Spacer()
        }
        .padding(.top, audioMode ? 34 : 46)
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.2), value: engine.osdMessage)

        if let resumed = engine.resumedFromMs, !audioMode {
            VStack {
                Spacer()
                HStack(spacing: 10) {
                    Text("Resumed at \(TimeFormat.string(ms: resumed))")
                    Button("Start Over") { engine.startOver() }
                        .buttonStyle(.borderless)
                    Button { engine.dismissResume() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background { ZStack { VisualEffectBackground(); Color.black.opacity(0.3) } }
                .clipShape(Capsule())
                .environment(\.colorScheme, .dark)
                .padding(.bottom, 108)
            }
            .transition(.opacity)
        }
    }

    private func hud(in size: CGSize) -> some View {
        let bottomPadding: CGFloat = audioMode ? 14 : 22
        let maxX = max(0, (size.width - QuickTimeHUD.width) / 2 - 8)
        let hudHeight: CGFloat = 70
        let maxUp = max(0, size.height - hudHeight - bottomPadding - 40)
        let raw = CGSize(width: hudOffset.width + hudDrag.width, height: hudOffset.height + hudDrag.height)
        let offset = CGSize(width: min(max(raw.width, -maxX), maxX), height: min(max(raw.height, -maxUp), 0))

        return VStack {
            Spacer()
            QuickTimeHUD(isInteracting: $hudInteracting)
                .offset(audioMode ? .zero : offset)
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .updating($hudDrag) { v, s, _ in s = v.translation }
                        .onEnded { v in
                            hudOffset = CGSize(
                                width: min(max(hudOffset.width + v.translation.width, -maxX), maxX),
                                height: min(max(hudOffset.height + v.translation.height, -maxUp), 0))
                        },
                    including: audioMode ? .subviews : .all
                )
                .padding(.bottom, bottomPadding)
        }
        .opacity(chromeVisible || !showsVideo ? 1 : 0)
        .allowsHitTesting(chromeVisible || !showsVideo)
        .animation(.easeInOut(duration: 0.25), value: chromeVisible)
    }

    // MARK: Behaviour

    private var windowTitle: String {
        if !engine.nowPlayingTitle.isEmpty { return engine.nowPlayingTitle }
        return "Cue"
    }

    private var shouldAutoHide: Bool { engine.isPlaying && showsVideo }

    private func configure(_ w: NSWindow) {
        w.identifier = NSUserInterfaceItemIdentifier(WindowActions.mainID)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.backgroundColor = .black
        w.isMovableByWindowBackground = false
        w.collectionBehavior.insert(.fullScreenPrimary)
        w.tabbingMode = .disallowed
    }

    /// Fits the window once per (file, size). Repeated triggers, such as the view re-appearing when
    /// macOS delivers an "open file" event, must not resize to a size from the previous file.
    private func fitVideo(_ size: CGSize) {
        guard let url = engine.currentURL else { return }
        audioMode = false
        let key = "\(url.absoluteString)|\(Int(size.width))x\(Int(size.height))"
        guard key != WindowActions.lastFitKey else { return }
        WindowActions.lastFitKey = key
        whenWindowExists { WindowActions.fit(videoSize: size) }
    }

    private func enterAudioMode() {
        guard let url = engine.currentURL else { return }
        audioMode = true
        let key = "\(url.absoluteString)|audio"
        guard key != WindowActions.lastFitKey else { return }
        WindowActions.lastFitKey = key
        whenWindowExists { WindowActions.fitAudio() }
    }

    /// On a cold launch the window may not exist yet when media is already open.
    private func whenWindowExists(_ action: @escaping () -> Void, attempt: Int = 0) {
        if WindowActions.mainWindow != nil || attempt >= 20 {
            action()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { whenWindowExists(action, attempt: attempt + 1) }
        }
    }

    private func updateRepresentedURL() {
        // Proxy icon behaviour (Cmd-click the title in the Window menu, drag the file) like QuickTime.
        WindowActions.mainWindow?.representedURL = engine.currentURL?.isFileURL == true ? engine.currentURL : nil
    }

    private func revealChrome() {
        if !chromeVisible { chromeVisible = true }
        NSCursor.setHiddenUntilMouseMoves(false)
        scheduleHide()
    }

    private func scheduleHide() {
        hideWork?.cancel()
        let work = DispatchWorkItem {
            if shouldAutoHide && !hudInteracting { hideChrome() }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Preferences.shared.controlsHideDelay, execute: work)
    }

    private func hideChrome() {
        hideWork?.cancel()
        chromeVisible = false
        if WindowActions.isFullscreen { NSCursor.setHiddenUntilMouseMoves(true) }
    }

    private func handleDrop(_ urls: [URL]) {
        let subs = urls.filter { OpenPanels.subtitleExtensions.contains($0.pathExtension.lowercased()) }
        let media = urls.filter { !subs.contains($0) }
        if engine.hasMedia { subs.forEach { engine.addSubtitle(url: $0) } }
        if !subs.isEmpty && engine.hasMedia { engine.flash("Subtitle added") }
        if !media.isEmpty { engine.open(urls: OpenPanels.expand(media)) }
    }
}

// MARK: - Right-click menu (VLC style)

@MainActor
enum ContextMenuBuilder {
    static func make(engine: PlayerEngine, openWindow: @escaping (String) -> Void) -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        let media = engine.hasMedia

        m.addItem(ActionMenuItem(engine.isPlaying ? "Pause" : "Play", enabled: media || !engine.playlist.isEmpty) { engine.togglePlayPause() })
        m.addItem(ActionMenuItem("Stop", enabled: media) { engine.stop() })
        m.addItem(ActionMenuItem("Previous", enabled: !engine.playlist.isEmpty) { engine.previous() })
        m.addItem(ActionMenuItem("Next", enabled: !engine.playlist.isEmpty) { engine.next() })
        m.addItem(.separator())

        m.submenu("Audio Track", items: engine.audioTracks.map { t in
            ActionMenuItem(t.name, checked: t.selected) { engine.select(track: t, type: libvlc_track_audio) }
        })
        var subs: [NSMenuItem] = [ActionMenuItem("Off", checked: !engine.subtitleTracks.contains { $0.selected }) {
            engine.select(track: nil, type: libvlc_track_text)
        }]
        subs += engine.subtitleTracks.map { t in
            ActionMenuItem(t.name, checked: t.selected) { engine.select(track: t, type: libvlc_track_text) }
        }
        subs.append(.separator())
        subs.append(ActionMenuItem("Add Subtitle File…") { OpenPanels.openSubtitle(engine) })
        m.submenu("Subtitles", items: subs)
        m.submenu("Playback Speed", items: PlayerEngine.speedPresets.map { r in
            ActionMenuItem(r == 1 ? "Normal" : SpeedFormat.string(r), checked: abs(engine.rate - r) < 0.01) {
                engine.setRateWithOSD(r)
            }
        })
        m.submenu("Aspect Ratio", items: PlayerEngine.aspectOptions.map { o in
            ActionMenuItem(o.label, checked: engine.aspectRatio == o.id) { engine.aspectRatio = o.id }
        })
        m.submenu("Crop", items: PlayerEngine.cropOptions.map { o in
            ActionMenuItem(o.label, checked: engine.cropRatio == o.id) { engine.cropRatio = o.id }
        })
        m.submenu("Deinterlace", items: PlayerEngine.deinterlaceOptions.map { o in
            ActionMenuItem(o.label, checked: engine.deinterlace == o.id) { engine.deinterlace = o.id }
        })
        m.addItem(.separator())

        m.addItem(ActionMenuItem(WindowActions.isFullscreen ? "Exit Full Screen" : "Enter Full Screen", enabled: engine.hasVideo) {
            WindowActions.toggleFullscreen()
        })
        m.addItem(ActionMenuItem("Float on Top", checked: engine.floatOnTop) { engine.floatOnTop.toggle() })
        m.addItem(ActionMenuItem("Loop", checked: engine.isLooping) { engine.isLooping.toggle() })
        m.addItem(.separator())
        m.addItem(ActionMenuItem("Copy Frame", enabled: engine.hasVideo) { engine.copyFrameToPasteboard() })
        m.addItem(ActionMenuItem("Take Snapshot", enabled: engine.hasVideo) {
            if let url = engine.takeSnapshot() { engine.flash("Saved \(url.lastPathComponent)") }
        })
        m.addItem(.separator())
        m.addItem(ActionMenuItem("Movie Inspector") { openWindow("media-info") })
        m.addItem(ActionMenuItem("Video Effects") { openWindow("video-effects") })
        m.addItem(ActionMenuItem("Equalizer") { openWindow("equalizer") })
        m.addItem(ActionMenuItem("Playlist") { openWindow("playlist") })
        return m
    }
}
