import SwiftUI

// MARK: - Thin QuickTime-style slider (scrubber and volume)

struct ThinSlider: View {
    var value: Double                       // 0...1
    var trackHeight: CGFloat = 4
    var hoverLabel: ((Double) -> String)?
    var onChanged: (Double) -> Void
    var onEnded: (Double) -> Void

    @State private var hover: Double?
    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let expanded = dragging || hover != nil
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.22))
                if let hover, !dragging {
                    Capsule().fill(Color.white.opacity(0.18)).frame(width: w * clamp(hover))
                }
                Capsule().fill(Color.white.opacity(0.92)).frame(width: w * clamp(value))
            }
            .frame(height: expanded ? trackHeight + 2 : trackHeight)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        dragging = true
                        onChanged(clamp(g.location.x / w))
                    }
                    .onEnded { g in
                        dragging = false
                        onEnded(clamp(g.location.x / w))
                    }
            )
            .onContinuousHover { phase in
                switch phase {
                case .active(let p): hover = clamp(p.x / w)
                case .ended: hover = nil
                }
            }
            .overlay(alignment: .topLeading) {
                if let hoverLabel, let at = dragging ? value : hover {
                    Text(hoverLabel(at))
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
                        .fixedSize()
                        .offset(x: min(max(w * at - 22, -8), w - 36), y: -20)
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeOut(duration: 0.12), value: expanded)
        }
        .frame(height: 16)
    }

    private func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }
}

// MARK: - The floating controller

struct QuickTimeHUD: View {
    @EnvironmentObject var engine: PlayerEngine
    @Environment(\.openWindow) private var openWindow
    @Binding var isInteracting: Bool

    @State private var scrub: Double?
    @State private var lastLiveSeek = Date.distantPast

    static let width: CGFloat = 480

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                HStack(spacing: 6) {
                    Button { engine.toggleMute() } label: {
                        Image(systemName: volumeIcon)
                            .font(.system(size: 13))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Mute (M)")
                    ThinSlider(value: engine.isMuted ? 0 : min(Double(engine.volume) / 100, 1),
                               trackHeight: 3,
                               hoverLabel: { "\(Int(($0 * 100).rounded()))%" },
                               onChanged: { setVolume($0) },
                               onEnded: { setVolume($0) })
                        .frame(width: 72)
                    Spacer()
                }

                HStack(spacing: 26) {
                    shuttleButton(icon: "backward.fill", active: engine.shuttleSpeed < 0, help: "Rewind (J)") {
                        engine.shuttleBackward()
                    }
                    Button { engine.togglePlayPause() } label: {
                        Image(systemName: engine.isPlaying && engine.shuttleSpeed == 0 ? "pause.fill" : "play.fill")
                            .font(.system(size: 24))
                            .frame(width: 30, height: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Play / Pause (Space)")
                    shuttleButton(icon: "forward.fill", active: engine.shuttleSpeed > 0, help: "Fast Forward (L)") {
                        engine.shuttleForward()
                    }
                }

                HStack(spacing: 14) {
                    Spacer()
                    TrackMenu()
                    moreMenu
                    if let url = engine.currentURL, url.isFileURL {
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up").font(.system(size: 13))
                        }
                        .buttonStyle(.plain)
                        .help("Share")
                    }
                    if engine.hasVideo {
                        Button { WindowActions.toggleFullscreen() } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 12, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .help("Full Screen (F)")
                    }
                }
            }

            HStack(spacing: 8) {
                Text(TimeFormat.string(ms: shownTime))
                    .frame(width: 50, alignment: .trailing)
                ThinSlider(value: scrub ?? engine.position,
                           hoverLabel: { TimeFormat.string(ms: Int64($0 * Double(engine.lengthMs))) },
                           onChanged: scrubChanged,
                           onEnded: scrubEnded)
                    .disabled(!engine.isSeekable)
                    .opacity(engine.isSeekable || !engine.hasMedia ? 1 : 0.5)
                Text(remaining)
                    .frame(width: 50, alignment: .leading)
            }
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.85))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.top, 9)
        .padding(.bottom, 6)
        .frame(width: Self.width)
        .background {
            ZStack {
                VisualEffectBackground(material: .hudWindow)
                Color.black.opacity(0.35)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
        .environment(\.colorScheme, .dark)
        .onHover { isInteracting = $0 || scrub != nil }
    }

    // MARK: Pieces

    private var moreMenu: some View {
        Menu {
            Picker("Playback Speed", selection: Binding(get: { engine.rate }, set: { engine.setRateWithOSD($0) })) {
                ForEach(PlayerEngine.speedPresets, id: \.self) { r in
                    Text(r == 1 ? "Normal" : SpeedFormat.string(r)).tag(r)
                }
            }
            Toggle("Loop", isOn: Binding(get: { engine.isLooping }, set: { engine.isLooping = $0 }))
            Toggle("Float on Top", isOn: $engine.floatOnTop)
            Divider()
            Button("Playlist") { openWindow(id: "playlist") }
            Button("Movie Inspector") { openWindow(id: "media-info") }
            Button("Video Effects") { openWindow(id: "video-effects") }
            Button("Equalizer") { openWindow(id: "equalizer") }
            Button("Track Synchronization") { openWindow(id: "sync") }
            Divider()
            Button("Take Snapshot") {
                if let url = engine.takeSnapshot() { engine.flash("Saved \(url.lastPathComponent)") }
            }
            .disabled(!engine.hasVideo)
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 13))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
    }

    private func shuttleButton(icon: String, active: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .foregroundStyle(active ? Color.accentColor : .white)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
                .overlay(alignment: .bottom) {
                    if active {
                        Text("\(abs(engine.shuttleSpeed))×")
                            .font(.system(size: 8, weight: .bold).monospacedDigit())
                            .offset(y: 9)
                    }
                }
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var volumeIcon: String {
        if engine.isMuted || engine.volume == 0 { return "speaker.slash.fill" }
        if engine.volume < 50 { return "speaker.wave.1.fill" }
        return engine.volume <= 100 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }

    private var shownTime: Int64 {
        if let scrub { return Int64(scrub * Double(engine.lengthMs)) }
        return engine.currentTimeMs
    }

    private var remaining: String {
        guard engine.lengthMs > 0 else { return "--:--" }
        return "−" + TimeFormat.string(ms: max(0, engine.lengthMs - shownTime))
    }

    private func setVolume(_ v: Double) {
        if engine.isMuted { engine.isMuted = false }
        engine.volume = Int((v * 100).rounded())
    }

    /// Live, keyframe-fast seeking while dragging (throttled), then an exact seek on release.
    private func scrubChanged(_ p: Double) {
        scrub = p
        isInteracting = true
        if Date().timeIntervalSince(lastLiveSeek) > 0.08 {
            lastLiveSeek = Date()
            engine.seekLive(toPosition: p)
        }
    }

    private func scrubEnded(_ p: Double) {
        engine.seek(toPosition: p)
        scrub = nil
    }
}

/// Audio and subtitle picker (the speech-bubble button, as in QuickTime).
struct TrackMenu: View {
    @EnvironmentObject var engine: PlayerEngine

    var body: some View {
        Menu {
            Section("Audio") {
                if engine.audioTracks.isEmpty { Text("No audio tracks") }
                ForEach(engine.audioTracks) { t in
                    Toggle(t.name, isOn: Binding(get: { t.selected }, set: { _ in engine.select(track: t, type: libvlc_track_audio) }))
                }
            }
            Section("Subtitles") {
                Toggle("Off", isOn: Binding(
                    get: { !engine.subtitleTracks.contains { $0.selected } },
                    set: { _ in engine.select(track: nil, type: libvlc_track_text) }))
                ForEach(engine.subtitleTracks) { t in
                    Toggle(t.name, isOn: Binding(get: { t.selected }, set: { _ in engine.select(track: t, type: libvlc_track_text) }))
                }
                Button("Add Subtitle File…") { OpenPanels.openSubtitle(engine) }
            }
        } label: {
            Image(systemName: "captions.bubble").font(.system(size: 13))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Audio and Subtitles")
    }
}

// MARK: - Small overlays

struct OSDBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 15, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background {
                ZStack { VisualEffectBackground(material: .hudWindow); Color.black.opacity(0.3) }
            }
            .clipShape(Capsule())
            .environment(\.colorScheme, .dark)
    }
}
