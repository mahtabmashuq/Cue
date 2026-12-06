import AppKit
import SwiftUI

/// Cue > Settings (Cmd-comma). Changes apply immediately. Options VLC only reads at startup are
/// marked with the engine badge and applied with Restart Engine (the current video resumes).
struct SettingsView: View {
    @EnvironmentObject var engine: PlayerEngine
    @EnvironmentObject var prefs: Preferences
    /// Reopens on the last tab used, like Apple's own apps.
    @AppStorage("settings.lastTab") private var tab = "general"

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }.tag("general")
            PlaybackSettings().tabItem { Label("Playback", systemImage: "play.circle") }.tag("playback")
            AudioSettings().tabItem { Label("Audio", systemImage: "speaker.wave.2") }.tag("audio")
            SubtitleSettings().tabItem { Label("Subtitles", systemImage: "captions.bubble") }.tag("subtitles")
            VideoSettings().tabItem { Label("Video", systemImage: "film") }.tag("video")
            AdvancedSettings().tabItem { Label("Advanced", systemImage: "slider.horizontal.3") }.tag("advanced")
        }
        // Width applies to the banner too, so its message wraps instead of widening the window.
        .safeAreaInset(edge: .top, spacing: 0) { EngineBanner() }
        .frame(width: 560)
    }
}

// MARK: - Shared pieces

/// Shown when startup-only settings changed, or when VLC rejected them.
private struct EngineBanner: View {
    @EnvironmentObject var engine: PlayerEngine
    @EnvironmentObject var prefs: Preferences

    var body: some View {
        if let warning = engine.engineWarning {
            banner(icon: "exclamationmark.triangle.fill", tint: .orange, text: warning, button: "Reset to Defaults") {
                prefs.resetToDefaults()
                engine.restartEngine()
            }
        } else if engine.engineNeedsRestart {
            banner(icon: "arrow.clockwise.circle.fill", tint: .accentColor,
                   text: "Some changes take effect when the playback engine restarts. The current video picks up where it is.",
                   button: "Restart Engine") { engine.restartEngine() }
        }
    }

    private func banner(icon: String, tint: Color, text: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: icon).foregroundStyle(tint).font(.title3)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(button, action: action).controlSize(.regular)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// Marks a setting that VLC only reads when the engine starts.
private struct EngineNote: View {
    var body: some View {
        Label("Applies when the engine restarts", systemImage: "arrow.clockwise")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

private struct NextFileNote: View {
    var body: some View {
        Label("Applies to the next file you open", systemImage: "doc")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

private func choicePicker<T: Hashable>(_ title: String, _ selection: Binding<T>, _ choices: [(T, String)]) -> some View {
    Picker(title, selection: selection) {
        ForEach(choices, id: \.0) { Text($0.1).tag($0.0) }
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @EnvironmentObject var prefs: Preferences
    @EnvironmentObject var engine: PlayerEngine

    var body: some View {
        Form {
            Section {
                Toggle("Resume videos where you left off", isOn: $prefs.resumePlayback)
                Toggle("Show on-screen messages", isOn: $prefs.showOnScreenMessages)
            } footer: {
                Text("On-screen messages confirm volume, speed and delay changes made with the keyboard.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Window") {
                choicePicker("Hide controls after", $prefs.controlsHideDelay, Preferences.hideDelays)
                Toggle("Float new windows on top", isOn: Binding(
                    get: { prefs.floatOnTopByDefault },
                    set: { prefs.floatOnTopByDefault = $0; engine.floatOnTop = $0 }))
            }
        }
        .formStyle(.grouped)
        .frame(height: 262)
    }
}

// MARK: - Playback

private struct PlaybackSettings: View {
    @EnvironmentObject var prefs: Preferences

    var body: some View {
        Form {
            Section("Arrow keys") {
                Picker("← → skip", selection: $prefs.skipSeconds) {
                    ForEach(Preferences.skipChoices, id: \.self) { Text("\($0) seconds").tag($0) }
                }
                choicePicker("⌥⌘ ← → skip", $prefs.longSkipSeconds, Preferences.longSkipChoices)
                Toggle("Step one frame when paused", isOn: $prefs.arrowsStepFramesWhenPaused)
            }
            Section {
                Toggle("Keep pitch when changing speed", isOn: $prefs.keepPitch)
            } header: {
                Text("Speed")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("When off, faster playback sounds higher, like a tape played fast.")
                        .font(.caption).foregroundStyle(.secondary)
                    EngineNote()
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 330)
    }
}

// MARK: - Audio

private struct AudioSettings: View {
    @EnvironmentObject var prefs: Preferences

    var body: some View {
        Form {
            Section {
                Toggle("Remember volume", isOn: $prefs.rememberVolume)
                Toggle("Remember equalizer", isOn: $prefs.rememberEqualizer)
            } header: {
                Text("Memory")
            } footer: {
                Text("For safety, a volume boost above 100% is never restored. Mute and speed always reset.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                choicePicker("Preferred language", $prefs.preferredAudioLanguage, Preferences.languages)
            } header: {
                Text("Audio track")
            } footer: {
                NextFileNote()
            }
            Section {
                choicePicker("ReplayGain", $prefs.replayGain, Preferences.replayGainModes)
            } header: {
                Text("Loudness")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Evens out loudness between songs that carry ReplayGain tags.")
                        .font(.caption).foregroundStyle(.secondary)
                    EngineNote()
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 400)
    }
}

// MARK: - Subtitles

private struct SubtitleSettings: View {
    @EnvironmentObject var prefs: Preferences
    /// Read once per launch: listing every installed font is slow and made the tab lag.
    private static let fontFamilies = NSFontManager.shared.availableFontFamilies.sorted()

    var body: some View {
        Form {
            Section {
                Toggle("Load matching subtitle files automatically", isOn: $prefs.autoLoadSubtitles)
                choicePicker("Match files", $prefs.subtitleMatching, Preferences.subtitleMatchingLevels)
                    .disabled(!prefs.autoLoadSubtitles)
                choicePicker("Preferred language", $prefs.preferredSubtitleLanguage, Preferences.languages)
                Toggle("Remember text size", isOn: $prefs.rememberSubtitleSize)
            } header: {
                Text("Loading")
            } footer: {
                Text("Matching applies when the engine restarts; the preferred language applies to the next file.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Picker("Font", selection: $prefs.subtitleFont) {
                    Text("System (Helvetica Neue)").tag("")
                    Divider()
                    ForEach(Self.fontFamilies, id: \.self) { Text($0).tag($0) }
                }
                choicePicker("Colour", $prefs.subtitleColor, Preferences.subtitleColors)
                Toggle("Bold", isOn: $prefs.subtitleBold)
                choicePicker("Outline", $prefs.subtitleOutline, Preferences.outlineChoices)
                choicePicker("Background box", $prefs.subtitleBackground, Preferences.backgroundChoices)
                choicePicker("Position", $prefs.subtitleMargin, Preferences.marginChoices)
                SubtitlePreview()
            } header: {
                Text("Appearance")
            } footer: {
                EngineNote()
            }
        }
        .formStyle(.grouped)
        .frame(height: 620)
    }
}

/// A live sample of the chosen subtitle style.
private struct SubtitlePreview: View {
    @EnvironmentObject var prefs: Preferences

    var body: some View {
        let rgb = prefs.subtitleColor
        let color = Color(red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
        let font: Font = prefs.subtitleFont.isEmpty ? .system(size: 20, weight: prefs.subtitleBold ? .bold : .medium)
            : .custom(prefs.subtitleFont, size: 20).weight(prefs.subtitleBold ? .bold : .regular)
        ZStack(alignment: .bottom) {
            LinearGradient(colors: [Color(white: 0.30), Color(white: 0.10)], startPoint: .top, endPoint: .bottom)
            Text("The quick brown fox jumps over the lazy dog")
                .font(font)
                .foregroundStyle(color)
                .shadow(color: .black.opacity(prefs.subtitleOutline == 0 ? 0 : 0.9), radius: CGFloat(prefs.subtitleOutline) / 3 + 0.5)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Color.black.opacity(Double(prefs.subtitleBackground) / 255), in: RoundedRectangle(cornerRadius: 4))
                .padding(.bottom, 10 + CGFloat(prefs.subtitleMargin) / 6)
        }
        .frame(height: 96)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel("Subtitle preview")
    }
}

// MARK: - Video

private struct VideoSettings: View {
    @EnvironmentObject var prefs: Preferences
    @EnvironmentObject var engine: PlayerEngine

    var body: some View {
        Form {
            Section {
                Toggle("Use hardware decoding (VideoToolbox)", isOn: $prefs.hardwareDecoding)
            } header: {
                Text("Decoding")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Hardware decoding saves battery and handles 4K and HEVC smoothly. Turn it off only if a file shows glitches.")
                        .font(.caption).foregroundStyle(.secondary)
                    EngineNote()
                }
            }
            Section {
                Picker("Deinterlace", selection: Binding(
                    get: { prefs.defaultDeinterlace },
                    set: { prefs.defaultDeinterlace = $0; engine.deinterlace = $0 })) {
                    ForEach(PlayerEngine.deinterlaceOptions) { Text($0.label).tag($0.id) }
                }
            } header: {
                Text("Default for new videos")
            } footer: {
                Text("Interlaced video comes from TV recordings and DVDs. Automatic detects it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                choicePicker("Skip loop filter", $prefs.loopFilterSkip, Preferences.loopFilterChoices)
                choicePicker("Decoder threads", $prefs.decoderThreads, Preferences.threadChoices)
            } header: {
                Text("Software decoder performance")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Skipping the loop filter speeds up software decoding of H.264 on slow machines at some cost in quality.")
                        .font(.caption).foregroundStyle(.secondary)
                    EngineNote()
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 470)
    }
}

// MARK: - Advanced

private struct AdvancedSettings: View {
    @EnvironmentObject var prefs: Preferences
    @EnvironmentObject var engine: PlayerEngine
    @State private var confirmReset = false
    @State private var cleared: String?

    var body: some View {
        Form {
            Section {
                choicePicker("Network streams", $prefs.networkCaching, Preferences.cachingChoices)
                choicePicker("Local files", $prefs.fileCaching, Preferences.cachingChoices)
                choicePicker("Live capture", $prefs.liveCaching, Preferences.cachingChoices)
                choicePicker("Discs", $prefs.discCaching, Preferences.cachingChoices)
            } header: {
                Text("Buffering (VLC caching)")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("More buffering rides out a slow network; less makes live streams start sooner.")
                        .font(.caption).foregroundStyle(.secondary)
                    NextFileNote()
                }
            }
            Section {
                Toggle("Reconnect dropped HTTP streams", isOn: $prefs.httpReconnect)
            } footer: {
                EngineNote()
            }
            Section {
                TextEditor(text: $prefs.customMediaOptions)
                    .font(.system(.body, design: .monospaced))
                    .frame(height: 60)
                    .accessibilityLabel("Custom VLC options")
            } header: {
                Text("Custom VLC options")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("One per line, for example :network-caching=1500. For safety VLC only accepts options it marks safe here; others are ignored.")
                        .font(.caption).foregroundStyle(.secondary)
                    NextFileNote()
                }
            }
            Section("Memory") {
                HStack {
                    Button("Forget Positions") { engine.clearResumePositions(); cleared = "Resume positions cleared." }
                    Button("Clear Recents") { engine.clearRecent(); cleared = "Recent files cleared." }
                    Button("Forget Volume & EQ") { prefs.forgetSessionMemory(); cleared = "Remembered volume and equalizer cleared." }
                }
                if let cleared { Text(cleared).font(.caption).foregroundStyle(.secondary) }
            }
            Section("Engine") {
                LabeledContent("VLC version") { Text(engine.libvlcVersion).textSelection(.enabled) }
                LabeledContent("Startup options") {
                    Text(engine.appliedEngineArguments.isEmpty ? "VLC defaults" : engine.appliedEngineArguments.joined(separator: "\n"))
                        .font(.system(.caption, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                }
                HStack {
                    Spacer()
                    Button("Reset All Settings to Defaults…", role: .destructive) { confirmReset = true }
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 640)
        .confirmationDialog("Reset all Cue settings to their defaults?", isPresented: $confirmReset) {
            Button("Reset and Restart Engine", role: .destructive) {
                prefs.resetToDefaults()
                engine.deinterlace = prefs.defaultDeinterlace
                engine.floatOnTop = prefs.floatOnTopByDefault
                engine.restartEngine()
            }
        } message: {
            Text("Resume positions, recent files and remembered volume are kept.")
        }
    }
}
