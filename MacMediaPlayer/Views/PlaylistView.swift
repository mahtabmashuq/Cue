import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PlaylistView: View {
    @EnvironmentObject var engine: PlayerEngine
    @State private var selection = Set<PlaylistItem.ID>()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Playlist").font(.headline)
                Spacer()
                Text("\(engine.playlist.count) items").font(.caption).foregroundStyle(.secondary)
            }
            .padding(10)

            List(selection: $selection) {
                ForEach(Array(engine.playlist.enumerated()), id: \.element.id) { idx, item in
                    HStack(spacing: 8) {
                        Image(systemName: idx == engine.currentIndex ? "speaker.wave.2.fill" : "film")
                            .foregroundStyle(idx == engine.currentIndex ? Color.accentColor : .secondary)
                            .frame(width: 16)
                        Text(item.title)
                            .lineLimit(1)
                            .fontWeight(idx == engine.currentIndex ? .semibold : .regular)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { engine.play(index: idx) }
                    .tag(item.id)
                    .contextMenu {
                        Button("Play") { engine.play(index: idx) }
                        if item.url.isFileURL {
                            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                        }
                        Button("Remove") { remove(ids: [item.id]) }
                    }
                }
                .onMove { engine.playlist.move(fromOffsets: $0, toOffset: $1) }
            }
            .onDeleteCommand { remove(ids: selection) }

            Divider()
            HStack {
                Button { OpenPanels.addFiles(engine) } label: { Image(systemName: "plus") }
                    .help("Add files")
                Button { remove(ids: selection) } label: { Image(systemName: "minus") }
                    .disabled(selection.isEmpty)
                    .help("Remove selected")
                Spacer()
                Button("Clear") { engine.stop(); engine.playlist.removeAll() }
            }
            .buttonStyle(.borderless)
            .padding(8)
        }
        .background(.background)
    }

    private func remove(ids: Set<PlaylistItem.ID>) {
        engine.playlist.removeAll { ids.contains($0.id) }
        selection.subtract(ids)
    }
}

// MARK: - Open panels

@MainActor
enum OpenPanels {
    static let subtitleExtensions: Set<String> = ["srt", "ass", "ssa", "sub", "vtt", "idx", "smi", "sami", "txt", "usf", "jss", "psb", "rt", "aqt", "mpl2"]

    static func openFiles(_ engine: PlayerEngine) {
        if let urls = pick(directories: true) { engine.open(urls: expand(urls)) }
    }

    static func addFiles(_ engine: PlayerEngine) {
        if let urls = pick(directories: true) { engine.enqueue(urls: expand(urls)) }
    }

    static func openSubtitle(_ engine: PlayerEngine) {
        let panel = NSOpenPanel()
        panel.title = "Add Subtitle File"
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { engine.addSubtitle(url: url) }
    }

    static func openAudioTrack(_ engine: PlayerEngine) {
        let panel = NSOpenPanel()
        panel.title = "Add Audio Track"
        panel.allowedContentTypes = [.audio]
        if panel.runModal() == .OK, let url = panel.url { engine.addAudioTrack(url: url) }
    }

    /// Folders are expanded into their media files (sorted), like VLC does.
    static func expand(_ urls: [URL]) -> [URL] {
        urls.flatMap { url -> [URL] in
            var isDir: ObjCBool = false
            guard url.isFileURL, FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
                return [url]
            }
            // DVD / Blu-ray folders are opened as discs.
            let fm = FileManager.default
            if fm.fileExists(atPath: url.appendingPathComponent("VIDEO_TS").path) || url.lastPathComponent == "VIDEO_TS" {
                return [URL(string: "dvd://" + url.path)!]
            }
            if fm.fileExists(atPath: url.appendingPathComponent("BDMV").path) {
                return [URL(string: "bluray://" + url.path)!]
            }
            let items = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey])?
                .compactMap { $0 as? URL } ?? []
            return items
                .filter { u in
                    guard let t = UTType(filenameExtension: u.pathExtension) else { return false }
                    return t.conforms(to: .audiovisualContent) || extraMediaExtensions.contains(u.pathExtension.lowercased())
                }
                .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
    }

    private static let extraMediaExtensions: Set<String> = ["mkv", "webm", "flac", "ogg", "ogv", "opus", "ts", "m2ts", "mts", "vob", "wmv", "wma", "flv", "rmvb", "rm", "ape", "mka", "divx", "xvid", "3gp", "nut", "y4m", "dts", "ac3", "m3u", "m3u8", "pls", "xspf", "cue", "iso"]

    private static func pick(directories: Bool) -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = directories
        panel.canChooseFiles = true
        return panel.runModal() == .OK ? panel.urls : nil
    }
}

// MARK: - Network stream sheet

struct OpenURLSheet: View {
    @EnvironmentObject var engine: PlayerEngine
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Open Network Stream").font(.headline)
            Text("http, https, rtsp, rtmp, rtp, udp, mms, ftp, smb, HLS (.m3u8), DASH (.mpd) and more.")
                .font(.caption).foregroundStyle(.secondary)
            TextField("https://example.com/stream.m3u8", text: $text)
                .textFieldStyle(.roundedBorder)
                .frame(width: 460)
                .onSubmit(openURL)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Open", action: openURL).keyboardShortcut(.defaultAction)
                    .disabled(URL(string: text.trimmingCharacters(in: .whitespaces))?.scheme == nil)
            }
        }
        .padding(20)
        .onAppear {
            if let s = NSPasteboard.general.string(forType: .string), URL(string: s)?.scheme != nil { text = s }
        }
    }

    private func openURL() {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespaces)), url.scheme != nil else { return }
        engine.open(urls: [url])
        dismiss()
    }
}
