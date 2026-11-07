import SwiftUI

// MARK: - Equalizer

struct EqualizerPanel: View {
    @EnvironmentObject var engine: PlayerEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Toggle("Enable", isOn: $engine.equalizerEnabled).toggleStyle(.switch)
                Spacer()
                Picker("Preset", selection: Binding(
                    get: { engine.equalizerPreset },
                    set: { engine.loadEqualizerPreset($0) }
                )) {
                    Text("Custom").tag(-1)
                    ForEach(Array(engine.equalizerPresetNames.enumerated()), id: \.offset) { i, name in
                        Text(name).tag(i)
                    }
                }
                .frame(width: 220)
            }

            HStack(alignment: .bottom, spacing: 10) {
                band(label: "Preamp", value: $engine.equalizerPreamp)
                Divider().frame(height: 180)
                ForEach(engine.equalizerBands.indices, id: \.self) { i in
                    band(label: freqLabel(engine.equalizerFrequencies[i]), value: Binding(
                        get: { engine.equalizerBands[i] },
                        set: { engine.equalizerBands[i] = $0; engine.equalizerPreset = -1 }
                    ))
                }
            }
            .disabled(!engine.equalizerEnabled)

            HStack {
                Spacer()
                Button("Flat") {
                    engine.equalizerBands = Array(repeating: 0, count: engine.equalizerBands.count)
                    engine.equalizerPreamp = 12
                    engine.equalizerPreset = -1
                }
            }
        }
        .padding(20)
        .frame(minWidth: 620)
    }

    private func band(label: String, value: Binding<Float>) -> some View {
        VStack(spacing: 6) {
            Text(String(format: "%+.1f", value.wrappedValue)).font(.caption2).monospacedDigit()
            Slider(value: value, in: -20...20)
                .rotationEffect(.degrees(-90))
                .frame(width: 150, height: 24)
                .frame(width: 36, height: 150)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func freqLabel(_ f: Float) -> String {
        f >= 1000 ? String(format: "%gk", f / 1000) : String(format: "%g", f)
    }
}

// MARK: - Video effects

struct VideoEffectsPanel: View {
    @EnvironmentObject var engine: PlayerEngine

    var body: some View {
        Form {
            Section {
                Toggle("Image adjust", isOn: $engine.adjustEnabled)
                slider("Brightness", $engine.brightness, 0...2)
                slider("Contrast", $engine.contrast, 0...2)
                slider("Saturation", $engine.saturation, 0...3)
                slider("Hue", $engine.hue, -180...180)
                slider("Gamma", $engine.gamma, 0.01...10)
                HStack { Spacer(); Button("Reset") { engine.resetAdjust() } }
            }
            Section("Geometry") {
                Picker("Aspect ratio", selection: $engine.aspectRatio) {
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
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
    }

    private func slider(_ title: String, _ v: Binding<Float>, _ r: ClosedRange<Float>) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: v, in: r)
                Text(String(format: "%.2f", v.wrappedValue)).monospacedDigit().frame(width: 48)
            }
        }
        .disabled(!engine.adjustEnabled)
    }
}

// MARK: - Track synchronisation

struct SyncPanel: View {
    @EnvironmentObject var engine: PlayerEngine

    var body: some View {
        Form {
            Section("Audio") {
                delayRow("Audio delay", $engine.audioDelayMs)
                Picker("Stereo mode", selection: $engine.stereoMode) {
                    ForEach(PlayerEngine.stereoOptions, id: \.0) { Text($0.1).tag($0.0) }
                }
            }
            Section("Subtitles") {
                delayRow("Subtitle delay", $engine.subtitleDelayMs)
                LabeledContent("Text scale") {
                    HStack {
                        Slider(value: $engine.subtitleScale, in: 0.1...5)
                        Text(String(format: "%.1fx", engine.subtitleScale)).monospacedDigit().frame(width: 40)
                    }
                }
            }
            Section("Playback") {
                LabeledContent("Speed") {
                    HStack {
                        Slider(value: $engine.rate, in: 0.25...4)
                        Text(String(format: "%.2fx", engine.rate)).monospacedDigit().frame(width: 48)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
    }

    private func delayRow(_ title: String, _ value: Binding<Int64>) -> some View {
        LabeledContent(title) {
            HStack {
                Stepper(value: value, in: -600_000...600_000, step: 50) {
                    Text("\(value.wrappedValue) ms").monospacedDigit()
                }
                Button("Reset") { value.wrappedValue = 0 }
            }
        }
    }
}

// MARK: - Media information

struct MediaInfoPanel: View {
    @EnvironmentObject var engine: PlayerEngine
    @State private var meta: [(String, String)] = []
    @State private var codecs: [(String, String)] = []

    var body: some View {
        Form {
            Section("General") {
                if meta.isEmpty { Text("Nothing is playing.").foregroundStyle(.secondary) }
                ForEach(meta.indices, id: \.self) { i in
                    LabeledContent(meta[i].0) { Text(meta[i].1).textSelection(.enabled).lineLimit(3) }
                }
            }
            Section("Codec") {
                ForEach(codecs.indices, id: \.self) { i in
                    LabeledContent(codecs[i].0) { Text(codecs[i].1).textSelection(.enabled) }
                }
                LabeledContent("Duration") { Text(TimeFormat.string(ms: engine.lengthMs)) }
            }
            Section {
                LabeledContent("Engine") { Text("libvlc \(engine.libvlcVersion)") }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 460, minHeight: 360)
        .onAppear(perform: refresh)
        .onChange(of: engine.currentIndex) { _, _ in refresh() }
        .onChange(of: engine.hasMedia) { _, _ in refresh() }
        .toolbar { Button("Refresh", systemImage: "arrow.clockwise", action: refresh) }
    }

    private func refresh() {
        meta = engine.metadata()
        codecs = engine.codecDetails()
    }
}
