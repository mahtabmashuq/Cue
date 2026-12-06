import Foundation

/// Every user setting Cue saves, plus the small amount of playback state it remembers between
/// launches. What is remembered, and why, is decided in docs/settings-and-memory.md.
///
/// Settings are split by where VLC accepts them:
///  - `mediaOptions`: options VLC marks "safe"; applied to each file as it opens.
///  - `engineArguments`: options VLC only reads at startup; applied by restarting the engine.
/// Every value offered in the UI comes from a list verified against the VLC 4 source.
@MainActor
final class Preferences: ObservableObject {
    static let shared = Preferences()
    private let store = UserDefaults.standard

    // MARK: General
    @Published var resumePlayback: Bool { didSet { save(resumePlayback, .resumePlayback) } }
    @Published var controlsHideDelay: Double { didSet { save(controlsHideDelay, .controlsHideDelay) } }
    @Published var floatOnTopByDefault: Bool { didSet { save(floatOnTopByDefault, .floatOnTopByDefault) } }
    @Published var showOnScreenMessages: Bool { didSet { save(showOnScreenMessages, .showOnScreenMessages) } }

    // MARK: Playback
    @Published var skipSeconds: Int { didSet { save(skipSeconds, .skipSeconds) } }
    @Published var longSkipSeconds: Int { didSet { save(longSkipSeconds, .longSkipSeconds) } }
    @Published var arrowsStepFramesWhenPaused: Bool { didSet { save(arrowsStepFramesWhenPaused, .arrowsStepFramesWhenPaused) } }
    @Published var keepPitch: Bool { didSet { save(keepPitch, .keepPitch) } }                       // engine

    // MARK: Audio
    @Published var rememberVolume: Bool { didSet { save(rememberVolume, .rememberVolume) } }
    @Published var rememberEqualizer: Bool { didSet { save(rememberEqualizer, .rememberEqualizer) } }
    @Published var replayGain: String { didSet { save(replayGain, .replayGain) } }                 // engine
    @Published var preferredAudioLanguage: String { didSet { save(preferredAudioLanguage, .preferredAudioLanguage) } }

    // MARK: Subtitles
    @Published var autoLoadSubtitles: Bool { didSet { save(autoLoadSubtitles, .autoLoadSubtitles) } }  // engine
    @Published var subtitleMatching: Int { didSet { save(subtitleMatching, .subtitleMatching) } }      // engine
    @Published var preferredSubtitleLanguage: String { didSet { save(preferredSubtitleLanguage, .preferredSubtitleLanguage) } }
    @Published var rememberSubtitleSize: Bool { didSet { save(rememberSubtitleSize, .rememberSubtitleSize) } }
    @Published var subtitleFont: String { didSet { save(subtitleFont, .subtitleFont) } }             // engine
    @Published var subtitleColor: Int { didSet { save(subtitleColor, .subtitleColor) } }               // engine
    @Published var subtitleBold: Bool { didSet { save(subtitleBold, .subtitleBold) } }                 // engine
    @Published var subtitleOutline: Int { didSet { save(subtitleOutline, .subtitleOutline) } }         // engine
    @Published var subtitleBackground: Int { didSet { save(subtitleBackground, .subtitleBackground) } } // engine
    @Published var subtitleMargin: Int { didSet { save(subtitleMargin, .subtitleMargin) } }           // engine

    // MARK: Video
    @Published var hardwareDecoding: Bool { didSet { save(hardwareDecoding, .hardwareDecoding) } }     // engine
    @Published var defaultDeinterlace: String { didSet { save(defaultDeinterlace, .defaultDeinterlace) } }
    @Published var loopFilterSkip: Int { didSet { save(loopFilterSkip, .loopFilterSkip) } }           // engine
    @Published var decoderThreads: Int { didSet { save(decoderThreads, .decoderThreads) } }           // engine

    // MARK: Streaming and advanced
    @Published var networkCaching: Int { didSet { save(networkCaching, .networkCaching) } }
    @Published var fileCaching: Int { didSet { save(fileCaching, .fileCaching) } }
    @Published var liveCaching: Int { didSet { save(liveCaching, .liveCaching) } }
    @Published var discCaching: Int { didSet { save(discCaching, .discCaching) } }
    @Published var httpReconnect: Bool { didSet { save(httpReconnect, .httpReconnect) } }             // engine
    @Published var customMediaOptions: String { didSet { save(customMediaOptions, .customMediaOptions) } }

    // MARK: Session memory (see docs/settings-and-memory.md)
    var lastVolume: Int {
        get { store.object(forKey: Key.lastVolume.rawValue) as? Int ?? 100 }
        set { store.set(newValue, forKey: Key.lastVolume.rawValue) }
    }
    var lastSubtitleScale: Float {
        get { store.object(forKey: Key.lastSubtitleScale.rawValue) as? Float ?? 1 }
        set { store.set(newValue, forKey: Key.lastSubtitleScale.rawValue) }
    }
    var lastEqualizer: SavedEqualizer? {
        get { store.data(forKey: Key.lastEqualizer.rawValue).flatMap { try? JSONDecoder().decode(SavedEqualizer.self, from: $0) } }
        set { store.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.lastEqualizer.rawValue) }
    }

    struct SavedEqualizer: Codable {
        var enabled: Bool, preamp: Float, bands: [Float], preset: Int
    }

    // MARK: Choices (values VLC accepts, verified against the VLC 4 source)

    static let hideDelays: [(Double, String)] = [(1.5, "1.5 seconds"), (2.5, "2.5 seconds"), (4, "4 seconds"), (6, "6 seconds")]
    static let skipChoices = [5, 10, 15, 30]
    static let longSkipChoices: [(Int, String)] = [(30, "30 seconds"), (60, "1 minute"), (120, "2 minutes"), (300, "5 minutes")]
    static let replayGainModes: [(String, String)] = [("none", "Off"), ("track", "Per track"), ("album", "Per album")]
    /// ISO 639-1 codes; VLC also accepts comma-separated lists. "" lets VLC choose.
    static let languages: [(String, String)] = [
        ("", "Automatic"), ("en", "English"), ("bn", "Bengali"), ("hi", "Hindi"), ("ur", "Urdu"),
        ("ar", "Arabic"), ("es", "Spanish"), ("fr", "French"), ("de", "German"), ("it", "Italian"),
        ("pt", "Portuguese"), ("ru", "Russian"), ("tr", "Turkish"), ("ja", "Japanese"), ("ko", "Korean"),
        ("zh", "Chinese"),
    ]
    static let subtitleMatchingLevels: [(Int, String)] = [
        (1, "Any subtitle file in the folder"), (2, "Name contains the movie name"),
        (3, "Movie name plus extra words (recommended)"), (4, "Exact movie name only"),
    ]
    static let subtitleColors: [(Int, String)] = [
        (0xFFFFFF, "White"), (0xFFFF00, "Yellow"), (0xC0C0C0, "Light Grey"), (0x00FFFF, "Cyan"), (0x00FF00, "Green"),
    ]
    /// freetype-outline-thickness list: 0, 2, 4, 6.
    static let outlineChoices: [(Int, String)] = [(0, "None"), (2, "Thin"), (4, "Normal"), (6, "Thick")]
    /// freetype-background-opacity is 0...255.
    static let backgroundChoices: [(Int, String)] = [(0, "None"), (64, "Light"), (128, "Medium"), (192, "Strong")]
    static let marginChoices: [(Int, String)] = [(0, "Default"), (20, "Raised a little"), (60, "Raised"), (120, "High")]
    /// avcodec-skiploopfilter list: 0 none, 1 non-ref, 2 bidir, 3 non-key, 4 all.
    static let loopFilterChoices: [(Int, String)] = [
        (0, "Never (best quality)"), (1, "Non-reference frames"), (2, "Bidirectional frames"),
        (3, "Non-key frames"), (4, "All frames (fastest)"),
    ]
    static let threadChoices: [(Int, String)] = [(0, "Automatic"), (1, "1"), (2, "2"), (4, "4"), (8, "8")]
    static let cachingChoices: [(Int, String)] = [
        (100, "100 ms (lowest delay)"), (300, "300 ms"), (1000, "1 second"), (3000, "3 seconds"), (10000, "10 seconds (most stable)"),
    ]

    // MARK: VLC arguments

    /// Startup-only VLC options. Only non-default values are passed, so a default Cue starts VLC
    /// exactly as it always has.
    var engineArguments: [String] {
        var a: [String] = []
        if !keepPitch { a.append("--no-audio-time-stretch") }
        if replayGain != "none" { a.append("--audio-replay-gain-mode=\(replayGain)") }
        if !autoLoadSubtitles {
            a.append("--no-sub-autodetect-file")
        } else if subtitleMatching != 3 {
            a.append("--sub-autodetect-fuzzy=\(subtitleMatching)")
        }
        if !subtitleFont.isEmpty { a.append("--freetype-font=\(subtitleFont)") }
        if subtitleColor != 0xFFFFFF { a.append("--freetype-color=\(subtitleColor)") }
        if subtitleBold { a.append("--freetype-bold") }
        if subtitleOutline != 4 { a.append("--freetype-outline-thickness=\(subtitleOutline)") }
        if subtitleBackground != 0 { a.append("--freetype-background-opacity=\(subtitleBackground)") }
        if subtitleMargin != 0 { a.append("--sub-margin=\(subtitleMargin)") }
        if !hardwareDecoding {
            // VLC 4 removed avcodec-hw: prefer the software decoder and give it no hardware device.
            a.append("--codec=avcodec,any")
            a.append("--dec-dev=none")
        }
        if loopFilterSkip != 0 { a.append("--avcodec-skiploopfilter=\(loopFilterSkip)") }
        if decoderThreads != 0 { a.append("--avcodec-threads=\(decoderThreads)") }
        if httpReconnect { a.append("--http-reconnect") }
        return a
    }

    /// Per-file options. Custom options are applied as untrusted, so VLC accepts only options
    /// it marks safe; anything that could write files or open outputs is ignored.
    var mediaOptions: [String] {
        var o = [":network-caching=\(networkCaching)", ":file-caching=\(fileCaching)",
                 ":live-caching=\(liveCaching)", ":disc-caching=\(discCaching)"]
        if !preferredAudioLanguage.isEmpty { o.append(":audio-language=\(preferredAudioLanguage)") }
        if !preferredSubtitleLanguage.isEmpty { o.append(":sub-language=\(preferredSubtitleLanguage)") }
        return o + customOptionTokens
    }

    var customOptionTokens: [String] {
        customMediaOptions
            .split(whereSeparator: { $0 == "\n" || $0 == " " })
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { $0.hasPrefix(":") ? $0 : ":" + $0.drop(while: { $0 == "-" }) }
    }

    // MARK: Reset

    func resetToDefaults() {
        for key in Key.allCases where !Key.memoryKeys.contains(key) { store.removeObject(forKey: key.rawValue) }
        load()
    }

    func forgetSessionMemory() {
        for key in Key.memoryKeys { store.removeObject(forKey: key.rawValue) }
    }

    // MARK: Storage

    enum Key: String, CaseIterable {
        case resumePlayback, controlsHideDelay, floatOnTopByDefault, showOnScreenMessages
        case skipSeconds, longSkipSeconds, arrowsStepFramesWhenPaused, keepPitch
        case rememberVolume, rememberEqualizer, replayGain, preferredAudioLanguage
        case autoLoadSubtitles, subtitleMatching, preferredSubtitleLanguage, rememberSubtitleSize
        case subtitleFont, subtitleColor, subtitleBold, subtitleOutline, subtitleBackground, subtitleMargin
        case hardwareDecoding, defaultDeinterlace, loopFilterSkip, decoderThreads
        case networkCaching, fileCaching, liveCaching, discCaching, httpReconnect, customMediaOptions
        case lastVolume, lastSubtitleScale, lastEqualizer

        static let memoryKeys: Set<Key> = [.lastVolume, .lastSubtitleScale, .lastEqualizer]
        var rawValue: String { "pref." + String(describing: self) }
        init?(rawValue: String) { nil }
    }

    private func save(_ value: Any, _ key: Key) { store.set(value, forKey: key.rawValue) }
    private func value<T>(_ key: Key, _ fallback: T) -> T { store.object(forKey: key.rawValue) as? T ?? fallback }

    private init() {
        // Placeholders; load() sets the real values (didSet does not fire during init).
        resumePlayback = true; controlsHideDelay = 2.5; floatOnTopByDefault = false; showOnScreenMessages = true
        skipSeconds = 10; longSkipSeconds = 60; arrowsStepFramesWhenPaused = true; keepPitch = true
        rememberVolume = true; rememberEqualizer = true; replayGain = "none"; preferredAudioLanguage = ""
        autoLoadSubtitles = true; subtitleMatching = 3; preferredSubtitleLanguage = ""; rememberSubtitleSize = true
        subtitleFont = ""; subtitleColor = 0xFFFFFF; subtitleBold = false; subtitleOutline = 4
        subtitleBackground = 0; subtitleMargin = 0
        hardwareDecoding = true; defaultDeinterlace = "auto"; loopFilterSkip = 0; decoderThreads = 0
        networkCaching = 1000; fileCaching = 1000; liveCaching = 300; discCaching = 300
        httpReconnect = false; customMediaOptions = ""
        load()
    }

    /// Reads saved values, falling back to defaults. Values outside the offered lists are
    /// replaced by the default, so a hand-edited or stale preference can never reach VLC.
    private func load() {
        func pick<T: Equatable>(_ key: Key, _ fallback: T, in allowed: [T]) -> T {
            let v: T = value(key, fallback); return allowed.contains(v) ? v : fallback
        }
        resumePlayback = value(.resumePlayback, true)
        controlsHideDelay = pick(.controlsHideDelay, 2.5, in: Self.hideDelays.map(\.0))
        floatOnTopByDefault = value(.floatOnTopByDefault, false)
        showOnScreenMessages = value(.showOnScreenMessages, true)
        skipSeconds = pick(.skipSeconds, 10, in: Self.skipChoices)
        longSkipSeconds = pick(.longSkipSeconds, 60, in: Self.longSkipChoices.map(\.0))
        arrowsStepFramesWhenPaused = value(.arrowsStepFramesWhenPaused, true)
        keepPitch = value(.keepPitch, true)
        rememberVolume = value(.rememberVolume, true)
        rememberEqualizer = value(.rememberEqualizer, true)
        replayGain = pick(.replayGain, "none", in: Self.replayGainModes.map(\.0))
        preferredAudioLanguage = pick(.preferredAudioLanguage, "", in: Self.languages.map(\.0))
        autoLoadSubtitles = value(.autoLoadSubtitles, true)
        subtitleMatching = pick(.subtitleMatching, 3, in: Self.subtitleMatchingLevels.map(\.0))
        preferredSubtitleLanguage = pick(.preferredSubtitleLanguage, "", in: Self.languages.map(\.0))
        rememberSubtitleSize = value(.rememberSubtitleSize, true)
        subtitleFont = value(.subtitleFont, "")
        subtitleColor = pick(.subtitleColor, 0xFFFFFF, in: Self.subtitleColors.map(\.0))
        subtitleBold = value(.subtitleBold, false)
        subtitleOutline = pick(.subtitleOutline, 4, in: Self.outlineChoices.map(\.0))
        subtitleBackground = pick(.subtitleBackground, 0, in: Self.backgroundChoices.map(\.0))
        subtitleMargin = pick(.subtitleMargin, 0, in: Self.marginChoices.map(\.0))
        hardwareDecoding = value(.hardwareDecoding, true)
        defaultDeinterlace = pick(.defaultDeinterlace, "auto", in: PlayerEngine.deinterlaceOptions.map(\.id))
        loopFilterSkip = pick(.loopFilterSkip, 0, in: Self.loopFilterChoices.map(\.0))
        decoderThreads = pick(.decoderThreads, 0, in: Self.threadChoices.map(\.0))
        networkCaching = pick(.networkCaching, 1000, in: Self.cachingChoices.map(\.0))
        fileCaching = pick(.fileCaching, 1000, in: Self.cachingChoices.map(\.0))
        liveCaching = pick(.liveCaching, 300, in: Self.cachingChoices.map(\.0))
        discCaching = pick(.discCaching, 300, in: Self.cachingChoices.map(\.0))
        httpReconnect = value(.httpReconnect, false)
        customMediaOptions = value(.customMediaOptions, "")
    }
}
