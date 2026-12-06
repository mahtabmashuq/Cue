import AppKit
import Combine
import Foundation

// MARK: - Models

struct TrackInfo: Identifiable, Hashable {
    let id: String
    let name: String
    let selected: Bool
}

struct PlaylistItem: Identifiable, Hashable, Codable {
    var id = UUID()
    let url: URL

    var title: String {
        if url.isFileURL { return url.deletingPathExtension().lastPathComponent }
        return url.absoluteString
    }
}

enum RepeatMode: String, CaseIterable, Identifiable {
    case off = "Off", all = "Repeat All", one = "Repeat One"
    var id: String { rawValue }
}

struct NamedOption: Identifiable, Hashable {
    let id: String
    let label: String
}

// MARK: - Engine

/// Thin, main-actor wrapper around a libvlc instance and media player.
/// Every capability here maps to a libvlc call compiled from the VLC source tree.
@MainActor
final class PlayerEngine: ObservableObject {
    static let shared = PlayerEngine()

    // libvlc handles
    private var instance: OpaquePointer?
    private(set) var player: OpaquePointer?
    private weak var drawable: NSView?
    private let prefs = Preferences.shared

    /// The startup-only VLC arguments the running engine was created with; Settings compares
    /// these with the current preferences to show "Restart Engine".
    @Published private(set) var appliedEngineArguments: [String] = []
    /// Set when VLC refused the chosen engine settings and Cue fell back to defaults.
    @Published private(set) var engineWarning: String?
    private var pendingResumeIsSilent = false

    // QuickTime-style state
    @Published private(set) var videoSize: CGSize = .zero
    @Published private(set) var currentURL: URL?
    /// 0 = normal playback, >0 fast-forward multiplier, <0 rewind multiplier.
    @Published private(set) var shuttleSpeed = 0
    @Published private(set) var osdMessage: String?
    @Published private(set) var resumedFromMs: Int64?
    /// True once playing media has been confirmed to have no video track (QuickTime's compact audio window).
    @Published private(set) var isAudioOnly = false
    private var mediaStart = Date.distantPast
    private var currentMedia: OpaquePointer?

    // Playback state
    @Published private(set) var isPlaying = false
    @Published private(set) var hasMedia = false
    @Published private(set) var currentTimeMs: Int64 = 0
    @Published private(set) var lengthMs: Int64 = 0
    @Published private(set) var position: Double = 0
    @Published private(set) var isSeekable = false
    @Published private(set) var hasVideo = false
    @Published private(set) var nowPlayingTitle = ""
    @Published private(set) var errorMessage: String?
    @Published private(set) var isRecording = false

    @Published var rate: Float = 1.0 {
        didSet { if shuttleSpeed == 0 { applyRate(rate) } }
    }
    @Published var volume: Int = 100 {
        didSet {
            applyVolume()
            if prefs.rememberVolume { prefs.lastVolume = volume }
        }
    }
    @Published var isMuted = false { didSet { libvlc_audio_set_mute(player, isMuted ? 1 : 0) } }

    // Tracks, titles, chapters
    @Published private(set) var audioTracks: [TrackInfo] = []
    @Published private(set) var videoTracks: [TrackInfo] = []
    @Published private(set) var subtitleTracks: [TrackInfo] = []
    @Published private(set) var titleCount = 0
    @Published private(set) var currentTitle = 0
    @Published private(set) var chapterCount = 0
    @Published private(set) var currentChapter = 0

    // Playlist
    @Published var playlist: [PlaylistItem] = []
    @Published private(set) var currentIndex: Int?
    @Published var shuffle = false
    @Published var repeatMode: RepeatMode = .off
    @Published private(set) var recentURLs: [URL] = []

    // Sync (milliseconds)
    @Published var audioDelayMs: Int64 = 0 { didSet { libvlc_audio_set_delay(player, audioDelayMs * 1000) } }
    @Published var subtitleDelayMs: Int64 = 0 { didSet { libvlc_video_set_spu_delay(player, subtitleDelayMs * 1000) } }
    @Published var subtitleScale: Float = 1.0 {
        didSet {
            libvlc_video_set_spu_text_scale(player, subtitleScale)
            if prefs.rememberSubtitleSize { prefs.lastSubtitleScale = subtitleScale }
        }
    }

    // Video options
    @Published var aspectRatio = "default" { didSet { applyAspect() } }
    @Published var cropRatio = "default" { didSet { applyCrop() } }
    @Published var zoom = "fit" { didSet { applyZoom() } }
    @Published var deinterlace = "auto" { didSet { applyDeinterlace() } }
    @Published var floatOnTop = false { didSet { applyFloat() } }

    // Video adjustments (VLC "adjust" filter)
    @Published var adjustEnabled = false { didSet { applyAdjust() } }
    @Published var brightness: Float = 1.0 { didSet { applyAdjust() } }
    @Published var contrast: Float = 1.0 { didSet { applyAdjust() } }
    @Published var saturation: Float = 1.0 { didSet { applyAdjust() } }
    @Published var hue: Float = 0 { didSet { applyAdjust() } }
    @Published var gamma: Float = 1.0 { didSet { applyAdjust() } }

    // Audio
    @Published var stereoMode: Int = 0 { didSet { applyStereo() } }
    @Published var equalizerEnabled = false { didSet { applyEqualizer() } }
    @Published var equalizerPreamp: Float = 12 { didSet { applyEqualizer() } }
    @Published var equalizerBands: [Float] = [] { didSet { applyEqualizer() } }
    @Published var equalizerPreset = -1

    // UI requests
    @Published var showOpenURLSheet = false

    let equalizerFrequencies: [Float]
    let equalizerPresetNames: [String]

    private var timer: Timer?
    private var userStopped = false
    private var lastState: libvlc_state_t = libvlc_NothingSpecial
    private var shuffleHistory: [Int] = []
    private var tracksSignature = ""
    private var shuttleTimer: Timer?
    private var osdWork: DispatchWorkItem?
    private var pendingResumeMs: Int64?
    private var lastResumeSave = Date.distantPast
    private static let resumeKey = "resumePositions"
    static let shuttleSteps = [2, 4, 8, 16, 32]
    static let rewindTick: TimeInterval = 0.2
    private var rewindTargetMs: Int64 = 0
    /// ISO 639 codes meaning "no language"; VLC hides these too.
    static let undeterminedLanguages: Set<String> = ["und", "mul", "zxx", "mis"]

    // MARK: Option tables (mirroring VLC's own menus)

    static let aspectOptions: [NamedOption] = [
        .init(id: "default", label: "Default"), .init(id: "1:1", label: "1:1"),
        .init(id: "4:3", label: "4:3"), .init(id: "5:4", label: "5:4"),
        .init(id: "16:9", label: "16:9"), .init(id: "16:10", label: "16:10"),
        .init(id: "221:100", label: "2.21:1"), .init(id: "235:100", label: "2.35:1"),
        .init(id: "239:100", label: "2.39:1"),
    ]
    static let cropOptions: [NamedOption] = [
        .init(id: "default", label: "Default"), .init(id: "16:10", label: "16:10"),
        .init(id: "16:9", label: "16:9"), .init(id: "4:3", label: "4:3"),
        .init(id: "185:100", label: "1.85:1"), .init(id: "221:100", label: "2.21:1"),
        .init(id: "235:100", label: "2.35:1"), .init(id: "239:100", label: "2.39:1"),
        .init(id: "5:3", label: "5:3"), .init(id: "5:4", label: "5:4"), .init(id: "1:1", label: "1:1"),
    ]
    static let zoomOptions: [NamedOption] = [
        .init(id: "fit", label: "Fit to Window"), .init(id: "fill", label: "Fill Window"),
        .init(id: "width", label: "Fit Width"), .init(id: "height", label: "Fit Height"),
        .init(id: "0.25", label: "1:4 Quarter"), .init(id: "0.5", label: "1:2 Half"),
        .init(id: "1", label: "1:1 Original"), .init(id: "2", label: "2:1 Double"),
    ]
    static let deinterlaceOptions: [NamedOption] = [
        .init(id: "auto", label: "Automatic"), .init(id: "off", label: "Off"),
        .init(id: "blend", label: "Blend"), .init(id: "bob", label: "Bob"),
        .init(id: "discard", label: "Discard"), .init(id: "linear", label: "Linear"),
        .init(id: "mean", label: "Mean"), .init(id: "x", label: "X"),
        .init(id: "yadif", label: "Yadif"), .init(id: "yadif2x", label: "Yadif (2x)"),
        .init(id: "phosphor", label: "Phosphor"), .init(id: "ivtc", label: "Film NTSC (IVTC)"),
    ]
    static let stereoOptions: [(Int, String)] = [
        (0, "Default"), (1, "Stereo"), (2, "Reverse Stereo"), (3, "Left"),
        (4, "Right"), (5, "Dolby Surround"), (7, "Mono"),
    ]
    static let speedPresets: [Float] = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0, 4.0]

    // MARK: Lifecycle

    private init() {
        // Equalizer tables are global in libvlc and do not need an instance.
        let bandCount = Int(libvlc_audio_equalizer_get_band_count())
        equalizerFrequencies = (0..<bandCount).map { libvlc_audio_equalizer_get_band_frequency(UInt32($0)) }
        equalizerPresetNames = (0..<Int(libvlc_audio_equalizer_get_preset_count())).map {
            String(cString: libvlc_audio_equalizer_get_preset_name(UInt32($0)))
        }
        equalizerBands = Array(repeating: 0, count: bandCount)

        createEngine()

        restoreSessionMemory()

        recentURLs = (UserDefaults.standard.array(forKey: "recentURLs") as? [String] ?? [])
            .compactMap(URL.init(string:))

        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    var libvlcVersion: String { String(cString: libvlc_get_version()) }

    // MARK: Engine (libvlc instance)

    /// Creates the libvlc instance and player with the user's startup-only VLC settings.
    /// If VLC rejects them, Cue starts with VLC's defaults instead of failing to play anything.
    private func createEngine() {
        let args = prefs.engineArguments
        var created = Self.makeInstance(args)
        engineWarning = nil
        if created == nil && !args.isEmpty {
            created = Self.makeInstance([])
            engineWarning = "VLC did not accept some engine settings, so Cue is using VLC's defaults. "
                + "Check Settings, or use Reset to Defaults."
        }
        instance = created
        appliedEngineArguments = created == nil ? [] : (engineWarning == nil ? args : [])
        #if DEBUG
        UITestHooks.attachLog(to: instance)
        #endif
        player = instance.flatMap { libvlc_media_player_new($0, nil, nil) }
        if instance == nil || player == nil {
            errorMessage = "libvlc failed to initialise. Check that the VLC plugins are bundled."
        }
        libvlc_media_player_set_video_title_display(player, libvlc_position_disable, 0)
        if let drawable { libvlc_media_player_set_nsobject(player, Unmanaged.passUnretained(drawable).toOpaque()) }
    }

    private static func makeInstance(_ args: [String]) -> OpaquePointer? {
        var cStrings = args.map { strdup($0) }
        defer { cStrings.forEach { free($0) } }
        return cStrings.withUnsafeMutableBufferPointer { buf in
            buf.baseAddress!.withMemoryRebound(to: UnsafePointer<CChar>?.self, capacity: buf.count) {
                libvlc_new(Int32(args.count), args.isEmpty ? nil : $0)
            }
        }
    }

    var engineNeedsRestart: Bool { prefs.engineArguments != appliedEngineArguments && engineWarning == nil }

    /// Rebuilds VLC with the current startup settings, then resumes the current video at the
    /// same position (without the "Resumed" banner).
    func restartEngine() {
        let index = currentIndex
        let resumeAt = currentTimeMs
        let wasPlaying = isPlaying
        let hadMedia = hasMedia
        cancelShuttle()
        saveResumePosition()
        userStopped = true
        if let player { libvlc_media_player_stop_async(player); libvlc_media_player_release(player) }
        if let instance { libvlc_release(instance) }
        player = nil
        instance = nil
        lastState = libvlc_NothingSpecial
        resetPlaybackState()
        hasMedia = false
        isPlaying = false
        createEngine()
        applyVolume()
        libvlc_audio_set_mute(player, isMuted ? 1 : 0)
        libvlc_video_set_spu_text_scale(player, subtitleScale)
        applyEqualizer()
        if hadMedia, let index {
            play(index: index)
            pendingResumeMs = resumeAt > 1000 ? resumeAt : nil
            pendingResumeIsSilent = true
            if !wasPlaying { pauseAfterResume = true }
        }
        flash(engineWarning == nil ? "Engine restarted" : "Engine restarted with defaults")
    }

    private var pauseAfterResume = false
    private var memoryRestored = false

    /// Applies what Cue remembers between launches (rules in docs/settings-and-memory.md).
    private func restoreSessionMemory() {
        if prefs.rememberVolume { volume = min(max(prefs.lastVolume, 0), 100) }   // never restore a boost above 100%
        if prefs.rememberSubtitleSize { subtitleScale = min(max(prefs.lastSubtitleScale, 0.5), 3) }
        if prefs.rememberEqualizer, let eq = prefs.lastEqualizer, eq.bands.count == equalizerBands.count {
            equalizerPreset = eq.preset
            equalizerPreamp = min(max(eq.preamp, -20), 20)
            equalizerBands = eq.bands.map { min(max($0, -20), 20) }
            equalizerEnabled = eq.enabled
        }
        deinterlace = prefs.defaultDeinterlace
        floatOnTop = prefs.floatOnTopByDefault
        memoryRestored = true
    }

    func attach(view: NSView) {
        drawable = view
        libvlc_media_player_set_nsobject(player, Unmanaged.passUnretained(view).toOpaque())
    }

    // MARK: Opening media

    func open(urls: [URL], playFirst: Bool = true) {
        guard !urls.isEmpty else { return }
        let start = playlist.count
        playlist.append(contentsOf: urls.map { PlaylistItem(url: $0) })
        if playFirst { play(index: start) }
    }

    func enqueue(urls: [URL]) {
        let wasEmpty = playlist.isEmpty
        playlist.append(contentsOf: urls.map { PlaylistItem(url: $0) })
        if wasEmpty { play(index: 0) }
    }

    func play(index: Int) {
        guard playlist.indices.contains(index) else { return }
        let url = playlist[index].url
        let media: OpaquePointer? = url.isFileURL
            ? libvlc_media_new_path(url.path)
            : libvlc_media_new_location(url.absoluteString)
        guard let media else {
            errorMessage = "Could not open \(url.lastPathComponent)"
            return
        }
        errorMessage = nil
        userStopped = false
        cancelShuttle()
        saveResumePosition()
        currentIndex = index
        currentURL = url
        videoSize = .zero
        isAudioOnly = false
        mediaStart = Date()
        resumedFromMs = nil
        pendingResumeMs = prefs.resumePlayback ? savedResumePosition(for: url) : nil
        pendingResumeIsSilent = false
        pauseAfterResume = false
        // Per-file VLC options from Settings. Added untrusted: VLC applies only options it marks safe.
        for option in prefs.mediaOptions { libvlc_media_add_option(media, option) }
        libvlc_media_player_set_media(player, media)
        // Keep our own reference: during a switch libvlc_media_player_get_media can still
        // return the previous item, which would leak its size and tracks into the new one.
        if let old = currentMedia { libvlc_media_release(old) }
        currentMedia = media
        libvlc_media_player_play(player)
        // Re-apply sticky settings for the new media.
        libvlc_media_player_set_rate(player, rate)
        applyEqualizer()
        applyAdjust()
        nowPlayingTitle = playlist[index].title
        tracksSignature = ""
        addRecent(url)
    }

    func addSubtitle(url: URL) {
        libvlc_media_player_add_slave(player, libvlc_media_slave_type_subtitle, url.absoluteString, true)
    }

    func addAudioTrack(url: URL) {
        libvlc_media_player_add_slave(player, libvlc_media_slave_type_audio, url.absoluteString, true)
    }

    private func addRecent(_ url: URL) {
        recentURLs.removeAll { $0 == url }
        recentURLs.insert(url, at: 0)
        recentURLs = Array(recentURLs.prefix(15))
        UserDefaults.standard.set(recentURLs.map(\.absoluteString), forKey: "recentURLs")
    }

    func clearRecent() {
        recentURLs = []
        UserDefaults.standard.removeObject(forKey: "recentURLs")
    }

    // MARK: Transport

    func togglePlayPause() {
        if !hasMedia {
            if let currentIndex { play(index: currentIndex) } else if !playlist.isEmpty { play(index: 0) }
            return
        }
        if shuttleSpeed != 0 {
            // QuickTime: pressing play while scanning returns to normal playback.
            cancelShuttle()
            libvlc_media_player_play(player)
            return
        }
        if isPlaying { libvlc_media_player_set_pause(player, 1) } else { libvlc_media_player_play(player) }
    }

    func pause() {
        cancelShuttle()
        if isPlaying { libvlc_media_player_set_pause(player, 1) }
    }

    func stop() {
        cancelShuttle()
        saveResumePosition()
        userStopped = true
        libvlc_media_player_stop_async(player)
    }

    // MARK: QuickTime shuttle (rewind / fast-forward scanning, J K L)

    /// Fast-forward: each press steps up 2x, 4x, 8x, 16x, 32x. From rewind it goes straight to 2x.
    func shuttleForward() {
        guard hasMedia else { return }
        let next = shuttleSpeed > 0 ? (Self.shuttleSteps.first { $0 > shuttleSpeed } ?? shuttleSpeed) : Self.shuttleSteps[0]
        if shuttleSpeed < 0 { finishRewind() }
        shuttleSpeed = next
        applyRate(Float(next))
        if !isPlaying { libvlc_media_player_play(player) }
        flash("▶▶ \(next)×")
    }

    /// Rewind: libvlc cannot decode backwards, so scanning back is done by seeking in steps.
    func shuttleBackward() {
        guard hasMedia, isSeekable else { return }
        let current = -shuttleSpeed
        let next = shuttleSpeed < 0 ? (Self.shuttleSteps.first { $0 > current } ?? current) : Self.shuttleSteps[0]
        if shuttleSpeed > 0 { applyRate(rate) }
        if shuttleSpeed >= 0 { rewindTargetMs = playerTimeMs() }
        shuttleSpeed = -next
        if isPlaying { libvlc_media_player_set_pause(player, 1) }
        if shuttleTimer == nil {
            shuttleTimer = Timer.scheduledTimer(withTimeInterval: Self.rewindTick, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.rewindTick() }
            }
        }
        flash("◀◀ \(next)×")
    }

    /// K: stop scanning and pause, like QuickTime.
    func shuttleStop() {
        cancelShuttle()
        if isPlaying { libvlc_media_player_set_pause(player, 1) }
    }

    /// L: start playing, then each press scans faster.
    func shuttlePlayOrForward() {
        if !isPlaying && shuttleSpeed == 0 { togglePlayPause() } else { shuttleForward() }
    }

    /// Each tick moves our own target back by speed x tick. The picture follows with fast
    /// (keyframe) seeks; the exact position is applied once when scanning stops. Reading the
    /// time back from the player is avoided because it lags behind pending seeks.
    private func rewindTick() {
        let target = max(0, rewindTargetMs - Int64(Double(-shuttleSpeed) * Self.rewindTick * 1000))
        rewindTargetMs = target
        libvlc_media_player_set_time(player, target * 1000, true)
        currentTimeMs = target
        if lengthMs > 0 { position = Double(target) / Double(lengthMs) }
        if target == 0 { cancelShuttle() }
    }

    /// Lands exactly on the rewind position (fast seeks only reach keyframes).
    private func finishRewind() {
        stopRewindTimer()
        seek(toMs: rewindTargetMs)
        currentTimeMs = rewindTargetMs
    }

    private func playerTimeMs() -> Int64 { max(0, libvlc_media_player_get_time(player) / 1000) }

    /// Changes the playback rate. VLC 4 (development) mis-tracks its clock after a rate change
    /// when audio is not the master clock (no audio, or Opus): playback silently stays at the old
    /// speed and the position later jumps back. An exact seek to the current position right
    /// after the change re-syncs the clock; verified with AAC, Opus and silent media.
    private func applyRate(_ r: Float) {
        libvlc_media_player_set_rate(player, r)
        guard hasMedia, isSeekable else { return }
        libvlc_media_player_set_time(player, libvlc_media_player_get_time(player), false)
    }

    private func stopRewindTimer() {
        shuttleTimer?.invalidate()
        shuttleTimer = nil
    }

    func cancelShuttle() {
        guard shuttleSpeed != 0 else { stopRewindTimer(); return }
        if shuttleSpeed < 0 { finishRewind() } else { applyRate(rate) }
        shuttleSpeed = 0
    }

    // MARK: QuickTime keyboard behaviour

    /// Arrow keys: step one frame when paused (QuickTime), jump 10 s while playing (VLC).
    func arrow(forward: Bool) {
        guard hasMedia else { return }
        cancelShuttle()
        let skip = prefs.skipSeconds
        if isPlaying || !prefs.arrowsStepFramesWhenPaused {
            jump(bySeconds: forward ? skip : -skip)
            flash(forward ? "+\(skip) s" : "−\(skip) s")
        } else if forward {
            nextFrame()
        } else {
            previousFrame()
        }
    }

    func goToStart() { cancelShuttle(); seek(toMs: 0) }
    func goToEnd() { cancelShuttle(); if lengthMs > 1000 { seek(toMs: lengthMs - 500) } }

    var isLooping: Bool {
        get { repeatMode == .one }
        set { repeatMode = newValue ? .one : .off; flash(newValue ? "Loop On" : "Loop Off") }
    }

    func startOver() {
        resumedFromMs = nil
        seek(toMs: 0)
    }

    func dismissResume() { resumedFromMs = nil }

    // MARK: On-screen messages (VLC-style OSD)

    func flash(_ message: String) {
        guard prefs.showOnScreenMessages else { return }
        osdMessage = message
        osdWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.osdMessage = nil }
        osdWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    // MARK: Resume where you left off

    private func savedResumePosition(for url: URL) -> Int64? {
        let all = UserDefaults.standard.dictionary(forKey: Self.resumeKey) as? [String: Int64] ?? [:]
        return all[url.absoluteString]
    }

    private func saveResumePosition() {
        guard let url = currentURL, lengthMs > 60_000 else { return }
        var all = UserDefaults.standard.dictionary(forKey: Self.resumeKey) as? [String: Int64] ?? [:]
        if currentTimeMs > 10_000 && currentTimeMs < lengthMs - 15_000 {
            all[url.absoluteString] = currentTimeMs
        } else {
            all.removeValue(forKey: url.absoluteString)
        }
        if all.count > 200 { all = Dictionary(uniqueKeysWithValues: all.suffix(200).map { ($0.key, $0.value) }) }
        UserDefaults.standard.set(all, forKey: Self.resumeKey)
    }

    func persistState() { saveResumePosition() }

    func clearResumePositions() {
        UserDefaults.standard.removeObject(forKey: Self.resumeKey)
        resumedFromMs = nil
    }

    // MARK: Copy frame (QuickTime Edit > Copy)

    func copyFrameToPasteboard() {
        guard hasVideo else { return }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("frame-\(UUID().uuidString).png")
        guard libvlc_video_take_snapshot(player, 0, tmp.path, 0, 0) == 0 else { return }
        // The snapshot is written asynchronously by the video output; wait briefly for it.
        DispatchQueue.global().async {
            for _ in 0..<20 where !FileManager.default.fileExists(atPath: tmp.path) { usleep(50_000) }
            usleep(50_000)
            DispatchQueue.main.async {
                if let img = NSImage(contentsOf: tmp) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([img])
                    self.flash("Frame copied")
                }
                try? FileManager.default.removeItem(at: tmp)
            }
        }
    }

    func next() {
        guard let i = nextIndex(auto: false) else { return }
        play(index: i)
    }

    func previous() {
        if currentTimeMs > 3000 { seek(toMs: 0); return }
        if shuffle, let last = shuffleHistory.popLast() { play(index: last); return }
        guard let current = currentIndex else { return }
        if current > 0 { play(index: current - 1) }
        else if repeatMode == .all, !playlist.isEmpty { play(index: playlist.count - 1) }
    }

    private func nextIndex(auto: Bool) -> Int? {
        guard !playlist.isEmpty else { return nil }
        if auto && repeatMode == .one { return currentIndex }
        if shuffle {
            if let c = currentIndex { shuffleHistory.append(c) }
            let candidates = playlist.indices.filter { $0 != currentIndex }
            return candidates.randomElement() ?? currentIndex
        }
        let n = (currentIndex ?? -1) + 1
        if n < playlist.count { return n }
        return repeatMode == .all ? 0 : nil
    }

    func seek(toPosition p: Double) {
        guard isSeekable else { return }
        libvlc_media_player_set_position(player, min(max(p, 0), 1), false)
        position = p
    }

    /// Fast (keyframe) seek used while dragging the scrubber.
    func seekLive(toPosition p: Double) {
        guard isSeekable else { return }
        cancelShuttle()
        libvlc_media_player_set_position(player, min(max(p, 0), 1), true)
        position = p
    }

    func seek(toMs ms: Int64) {
        libvlc_media_player_set_time(player, max(0, ms) * 1000, false) // libvlc 4 uses microseconds
    }

    func jump(bySeconds s: Int) {
        guard hasMedia else { return }
        libvlc_media_player_jump_time(player, Int64(s) * 1_000_000)
    }

    func nextFrame() { libvlc_media_player_next_frame(player) }
    func previousFrame() { libvlc_media_player_previous_frame(player) }

    func faster() { setRateWithOSD(Self.speedPresets.first { $0 > rate + 0.01 } ?? rate) }
    func slower() { setRateWithOSD(Self.speedPresets.last { $0 < rate - 0.01 } ?? rate) }
    func fineFaster() { setRateWithOSD(min(rate + 0.1, 8)) }
    func fineSlower() { setRateWithOSD(max(rate - 0.1, 0.1)) }

    func setRateWithOSD(_ r: Float) {
        cancelShuttle()
        rate = (r * 100).rounded() / 100
        flash("Speed " + SpeedFormat.string(rate))
    }

    func changeVolume(by delta: Int) {
        volume = min(max(volume + delta, 0), 200)
        if isMuted && delta > 0 { isMuted = false }
        flash("Volume \(volume)%")
    }

    func toggleMute() {
        isMuted.toggle()
        flash(isMuted ? "Muted" : "Volume \(volume)%")
    }

    func adjustAudioDelay(_ deltaMs: Int64) {
        audioDelayMs += deltaMs
        flash("Audio delay \(audioDelayMs) ms")
    }

    func adjustSubtitleDelay(_ deltaMs: Int64) {
        subtitleDelayMs += deltaMs
        flash("Subtitle delay \(subtitleDelayMs) ms")
    }

    private func applyVolume() { libvlc_audio_set_volume(player, Int32(volume)) }

    // MARK: Titles & chapters

    func setTitle(_ t: Int) { libvlc_media_player_set_title(player, UInt32(t)) }
    func setChapter(_ c: Int) { libvlc_media_player_set_chapter(player, Int32(c)) }
    func nextChapter() { libvlc_media_player_next_chapter(player) }
    func previousChapter() { libvlc_media_player_previous_chapter(player) }

    // MARK: Tracks

    func select(track: TrackInfo?, type: libvlc_track_type_t) {
        guard let track else {
            libvlc_media_player_unselect_track_type(player, type)
            tracksSignature = ""
            return
        }
        if let t = libvlc_media_player_get_track_from_id(player, track.id) {
            libvlc_media_player_select_track(player, t)
            libvlc_media_track_release(t)
        }
        tracksSignature = ""
    }

    private func readTracks(_ type: libvlc_track_type_t) -> [TrackInfo] {
        guard let list = libvlc_media_player_get_tracklist(player, type, false) else { return [] }
        defer { libvlc_media_tracklist_delete(list) }
        var out: [TrackInfo] = []
        for i in 0..<libvlc_media_tracklist_count(list) {
            let t = libvlc_media_tracklist_at(list, i).pointee
            let id = t.psz_id.map { String(cString: $0) } ?? "\(i)"
            var name = t.psz_name.map { String(cString: $0) } ?? "Track \(i + 1)"
            if let lang = t.psz_language.map({ String(cString: $0) }), !lang.isEmpty, !Self.undeterminedLanguages.contains(lang.lowercased()), !name.contains(lang) {
                name += " [\(lang)]"
            }
            out.append(TrackInfo(id: id, name: name, selected: t.selected))
        }
        return out
    }

    /// Codec level information for the Media Information panel.
    func codecDetails() -> [(String, String)] {
        var rows: [(String, String)] = []
        for (type, label) in [(libvlc_track_video, "Video"), (libvlc_track_audio, "Audio"), (libvlc_track_text, "Subtitle")] {
            guard let list = libvlc_media_player_get_tracklist(player, type, false) else { continue }
            for i in 0..<libvlc_media_tracklist_count(list) {
                let t = libvlc_media_tracklist_at(list, i).pointee
                var parts = ["codec \(fourcc(t.i_codec))"]
                if type == libvlc_track_video, let v = t.u.video?.pointee {
                    parts.append("\(v.i_width)x\(v.i_height)")
                    if v.i_frame_rate_den > 0 {
                        parts.append(String(format: "%.3f fps", Double(v.i_frame_rate_num) / Double(v.i_frame_rate_den)))
                    }
                }
                if type == libvlc_track_audio, let a = t.u.audio?.pointee {
                    parts.append("\(a.i_channels) ch")
                    parts.append("\(a.i_rate) Hz")
                }
                if t.i_bitrate > 0 { parts.append("\(t.i_bitrate / 1000) kb/s") }
                if let l = t.psz_language.map({ String(cString: $0) }), !l.isEmpty { parts.append(l) }
                rows.append(("\(label) #\(i + 1)", parts.joined(separator: " · ")))
            }
            libvlc_media_tracklist_delete(list)
        }
        return rows
    }

    func metadata() -> [(String, String)] {
        guard let media = currentMedia else { return [] }
        let keys: [(libvlc_meta_t, String)] = [
            (libvlc_meta_Title, "Title"), (libvlc_meta_Artist, "Artist"), (libvlc_meta_Album, "Album"),
            (libvlc_meta_Genre, "Genre"), (libvlc_meta_Date, "Date"), (libvlc_meta_TrackNumber, "Track"),
            (libvlc_meta_Description, "Description"), (libvlc_meta_Copyright, "Copyright"),
            (libvlc_meta_Publisher, "Publisher"), (libvlc_meta_EncodedBy, "Encoded by"),
            (libvlc_meta_NowPlaying, "Now playing"), (libvlc_meta_Language, "Language"),
            (libvlc_meta_URL, "URL"),
        ]
        var rows: [(String, String)] = []
        for (k, label) in keys {
            if let c = libvlc_media_get_meta(media, k) {
                let s = String(cString: c)
                libvlc_free(c)
                if !s.isEmpty { rows.append((label, s)) }
            }
        }
        if let m = libvlc_media_get_mrl(media) {
            rows.append(("Location", String(cString: m)))
            libvlc_free(m)
        }
        return rows
    }

    private func fourcc(_ v: UInt32) -> String {
        let bytes = [v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, (v >> 24) & 0xff]
        return String(bytes.map { Character(UnicodeScalar(UInt8($0))) }).trimmingCharacters(in: .whitespaces)
    }

    // MARK: Video

    private func applyAspect() {
        libvlc_video_set_aspect_ratio(player, aspectRatio == "default" ? nil : aspectRatio)
    }

    private func applyCrop() {
        let parts = cropRatio.split(separator: ":").compactMap { UInt32($0) }
        if parts.count == 2 { libvlc_video_set_crop_ratio(player, parts[0], parts[1]) }
        else { libvlc_video_set_crop_ratio(player, 0, 0) }
    }

    private func applyZoom() {
        switch zoom {
        case "fit": libvlc_video_set_display_fit(player, libvlc_video_fit_smaller)
        case "fill": libvlc_video_set_display_fit(player, libvlc_video_fit_larger)
        case "width": libvlc_video_set_display_fit(player, libvlc_video_fit_width)
        case "height": libvlc_video_set_display_fit(player, libvlc_video_fit_height)
        default:
            libvlc_video_set_display_fit(player, libvlc_video_fit_none)
            libvlc_video_set_scale(player, Float(zoom) ?? 1)
        }
    }

    private func applyDeinterlace() {
        switch deinterlace {
        case "auto": libvlc_video_set_deinterlace(player, -1, nil)
        case "off": libvlc_video_set_deinterlace(player, 0, nil)
        default: libvlc_video_set_deinterlace(player, 1, deinterlace)
        }
    }

    private func applyAdjust() {
        let opt = { (o: libvlc_video_adjust_option_t) in UInt32(o.rawValue) }
        libvlc_video_set_adjust_int(player, opt(libvlc_adjust_Enable), adjustEnabled ? 1 : 0)
        guard adjustEnabled else { return }
        libvlc_video_set_adjust_float(player, opt(libvlc_adjust_Brightness), brightness)
        libvlc_video_set_adjust_float(player, opt(libvlc_adjust_Contrast), contrast)
        libvlc_video_set_adjust_float(player, opt(libvlc_adjust_Saturation), saturation)
        libvlc_video_set_adjust_float(player, opt(libvlc_adjust_Hue), hue)
        libvlc_video_set_adjust_float(player, opt(libvlc_adjust_Gamma), gamma)
    }

    func resetAdjust() {
        brightness = 1; contrast = 1; saturation = 1; hue = 0; gamma = 1
    }

    private func applyFloat() {
        for w in NSApp.windows where w.identifier?.rawValue.hasPrefix("main") == true || w.isMainWindow {
            w.level = floatOnTop ? .floating : .normal
        }
    }

    @discardableResult
    func takeSnapshot() -> URL? {
        let dir = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let url = dir.appendingPathComponent("Snapshot \(stamp).png")
        let ok = libvlc_video_take_snapshot(player, 0, url.path, 0, 0) == 0
        return ok ? url : nil
    }

    func toggleRecording() {
        let dir = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        isRecording.toggle()
        libvlc_media_player_record(player, isRecording, dir.path)
    }

    // MARK: Audio

    private func applyStereo() {
        libvlc_audio_set_stereomode(player, libvlc_audio_output_stereomode_t(rawValue: UInt32(stereoMode)))
    }

    func loadEqualizerPreset(_ index: Int) {
        guard let eq = libvlc_audio_equalizer_new_from_preset(UInt32(index)) else { return }
        defer { libvlc_audio_equalizer_release(eq) }
        equalizerPreset = index
        equalizerPreamp = libvlc_audio_equalizer_get_preamp(eq)
        equalizerBands = (0..<equalizerFrequencies.count).map {
            libvlc_audio_equalizer_get_amp_at_index(eq, UInt32($0))
        }
        equalizerEnabled = true
    }

    private func applyEqualizer() {
        // Only save once startup restore is done; before that the empty initial bands would
        // overwrite the remembered equalizer.
        if memoryRestored, prefs.rememberEqualizer, equalizerBands.count == equalizerFrequencies.count {
            prefs.lastEqualizer = .init(enabled: equalizerEnabled, preamp: equalizerPreamp,
                                        bands: equalizerBands, preset: equalizerPreset)
        }
        guard let player else { return }
        guard equalizerEnabled, let eq = libvlc_audio_equalizer_new() else {
            libvlc_media_player_set_equalizer(player, nil)
            return
        }
        libvlc_audio_equalizer_set_preamp(eq, equalizerPreamp)
        for (i, amp) in equalizerBands.enumerated() {
            libvlc_audio_equalizer_set_amp_at_index(eq, amp, UInt32(i))
        }
        libvlc_media_player_set_equalizer(player, eq)
        libvlc_audio_equalizer_release(eq)
    }

    // MARK: Polling

    private func poll() {
        guard let player else { return }
        let state = libvlc_media_player_get_state(player)
        isPlaying = state == libvlc_Playing || state == libvlc_Opening
        hasMedia = state == libvlc_Playing || state == libvlc_Paused || state == libvlc_Opening

        if hasMedia {
            lengthMs = max(0, libvlc_media_player_get_length(player) / 1000)
            if shuttleSpeed < 0 {
                // While rewinding, the player's time lags behind the pending seeks; show the target.
                currentTimeMs = rewindTargetMs
                position = lengthMs > 0 ? Double(rewindTargetMs) / Double(lengthMs) : 0
            } else {
                currentTimeMs = max(0, libvlc_media_player_get_time(player) / 1000)
                position = max(0, libvlc_media_player_get_position(player))
            }
            isSeekable = libvlc_media_player_is_seekable(player)
            titleCount = Int(max(0, libvlc_media_player_get_title_count(player)))
            currentTitle = Int(max(0, libvlc_media_player_get_title(player)))
            chapterCount = Int(max(0, libvlc_media_player_get_chapter_count(player)))
            currentChapter = Int(max(0, libvlc_media_player_get_chapter(player)))
            refreshTracksIfNeeded()
            // Track facts come from the current media object, never from the player: while VLC
            // switches files the player can still report the previous file's streams for a moment.
            // VLC 4 also opens a video output for audio (visualisations), so a real video track is required.
            let info = mediaStreamInfo()
            hasVideo = state == libvlc_Playing || state == libvlc_Paused
                ? (libvlc_media_player_has_vout(player) > 0 && info.videoSize != nil)
                : hasVideo && info.videoSize != nil
            refreshNowPlaying()
            if state == libvlc_Playing || state == libvlc_Paused, var size = info.videoSize {
                let parts = aspectRatio.split(separator: ":").compactMap { Double($0) }
                if parts.count == 2, parts[1] > 0 { size.width = (size.height * parts[0] / parts[1]).rounded() }
                if size != videoSize { videoSize = size }
            }
            let audioOnly = state == libvlc_Playing && info.videoSize == nil && info.hasAudio
                && Date().timeIntervalSince(mediaStart) > 1.0
            if audioOnly != isAudioOnly && (audioOnly || info.videoSize != nil) { isAudioOnly = audioOnly }

            if let resume = pendingResumeMs, isSeekable, lengthMs > 0, state == libvlc_Playing {
                pendingResumeMs = nil
                if resume < lengthMs - 15_000 {
                    seek(toMs: resume)
                    if pendingResumeIsSilent {
                        pendingResumeIsSilent = false
                        if pauseAfterResume { pauseAfterResume = false; libvlc_media_player_set_pause(player, 1) }
                    } else {
                        resumedFromMs = resume
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in self?.resumedFromMs = nil }
                }
            }
            if Date().timeIntervalSince(lastResumeSave) > 5 {
                lastResumeSave = Date()
                saveResumePosition()
            }
        }

        if state == libvlc_Error, lastState != libvlc_Error {
            errorMessage = "VLC could not play this media."
        }

        // Natural end of media: advance the playlist.
        let ended = (state == libvlc_Stopped || state == libvlc_NothingSpecial)
            && (lastState == libvlc_Playing || lastState == libvlc_Stopping)
        if ended {
            cancelShuttle()
            if let url = currentURL, !userStopped {
                // Finished: forget the resume point.
                var all = UserDefaults.standard.dictionary(forKey: Self.resumeKey) as? [String: Int64] ?? [:]
                all.removeValue(forKey: url.absoluteString)
                UserDefaults.standard.set(all, forKey: Self.resumeKey)
            }
            resetPlaybackState()
            if !userStopped, let n = nextIndex(auto: true) { play(index: n) }
        }
        lastState = state
    }

    private func resetPlaybackState() {
        currentTimeMs = 0; position = 0; hasVideo = false
        audioTracks = []; videoTracks = []; subtitleTracks = []
        titleCount = 0; chapterCount = 0
        isRecording = false
    }

    /// Display size of the current media's first video stream (sample aspect ratio and rotation
    /// applied), and whether it has audio. Read from the media object so it can never be stale.
    private func mediaStreamInfo() -> (videoSize: CGSize?, hasAudio: Bool) {
        guard let media = currentMedia else { return (nil, false) }

        var hasAudio = false
        if let list = libvlc_media_get_tracklist(media, libvlc_track_audio) {
            hasAudio = libvlc_media_tracklist_count(list) > 0
            libvlc_media_tracklist_delete(list)
        }

        var size: CGSize?
        if let list = libvlc_media_get_tracklist(media, libvlc_track_video) {
            defer { libvlc_media_tracklist_delete(list) }
            for i in 0..<libvlc_media_tracklist_count(list) {
                guard let v = libvlc_media_tracklist_at(list, i).pointee.u.video?.pointee,
                      v.i_width > 0, v.i_height > 0 else { continue }
                var w = Double(v.i_width), h = Double(v.i_height)
                if v.i_sar_num > 0, v.i_sar_den > 0 { w = (w * Double(v.i_sar_num) / Double(v.i_sar_den)).rounded() }
                // Orientations 4...7 are transposed or rotated by 90 degrees: swap the axes.
                if v.i_orientation.rawValue >= libvlc_video_orient_left_top.rawValue { swap(&w, &h) }
                size = CGSize(width: w, height: h)
                break
            }
        }
        return (size, hasAudio)
    }

    private func refreshTracksIfNeeded() {
        let a = readTracks(libvlc_track_audio)
        let v = readTracks(libvlc_track_video)
        let s = readTracks(libvlc_track_text)
        let sig = (a + v + s).map { "\($0.id)\($0.selected)" }.joined()
        guard sig != tracksSignature else { return }
        tracksSignature = sig
        audioTracks = a; videoTracks = v; subtitleTracks = s
    }

    private func refreshNowPlaying() {
        guard let media = currentMedia else { return }
        func meta(_ k: libvlc_meta_t) -> String? {
            guard let c = libvlc_media_get_meta(media, k) else { return nil }
            defer { libvlc_free(c) }
            let s = String(cString: c)
            return s.isEmpty ? nil : s
        }
        if let np = meta(libvlc_meta_NowPlaying) { nowPlayingTitle = np; return }
        if let t = meta(libvlc_meta_Title) {
            nowPlayingTitle = meta(libvlc_meta_Artist).map { "\($0) · \(t)" } ?? t
        }
    }
}

// MARK: - Formatting

enum SpeedFormat {
    /// 0.25×, 0.5×, 1.25×, 2× (never rounds 1.25 to 1.2).
    static func string(_ r: Float) -> String {
        var s = String(format: "%.2f", r)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s + "×"
    }
}

enum TimeFormat {
    static func string(ms: Int64) -> String {
        let total = max(0, ms / 1000)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}
