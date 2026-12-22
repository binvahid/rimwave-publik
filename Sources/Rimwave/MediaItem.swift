import AppKit
import ImageIO

/// One complete system Now Playing snapshot. All numeric times in the adapter
/// wire format are microseconds, including the Unix timestamp.
struct MediaSnapshot: Decodable {
    struct Command: Decodable {
        let id: Int
        let enabled: Bool?
    }
    let bundleIdentifier: String?
    let parentApplicationBundleIdentifier: String?
    let processIdentifier: Int32?
    let title: String?
    let artist: String?
    let album: String?
    let mediaType: MediaType?
    let contentItemIdentifier: ContentID?
    let playing: Bool?
    let playbackRate: Double?
    let durationMicros: Double?
    let elapsedTimeMicros: Double?
    let timestampEpochMicros: Double?
    var artworkData: Data?
    let supportedCommands: [Command]?
    let prohibitsSkip: Bool?

    // The adapter forwards fields as supplied by each player. An unfamiliar
    // type or numeric content ID must not discard the entire playback event.
    enum MediaType: Decodable {
        case audio, video, unknown

        init(from decoder: Decoder) throws {
            let field = try decoder.singleValueContainer()
            let value = (try? field.decode(String.self))?.lowercased()
                ?? (try? field.decode(Int.self)).map(String.init)
            switch value {
            case "1", "audio", "music": self = .audio
            case "2", "video", "movie": self = .video
            default: self = .unknown
            }
        }
    }

    struct ContentID: Decodable {
        let host: String?
        init(from decoder: Decoder) throws {
            let value = try? decoder.singleValueContainer().decode(String.self)
            host = value.flatMap { URL(string: $0)?.host?.lowercased() }
        }
    }

    // Classify the original client before resolving a web app to its browser.
    // Only Now Playing metadata is used. No browser automation or tab access.
    func isVideo(artworkSize: CGSize?) -> Bool {
        if mediaType == .video { return true }
        let client = bundleIdentifier?.lowercased() ?? ""
        let parent = parentApplicationBundleIdentifier?.lowercased() ?? client
        for id in [client, parent] {
            if id.hasSuffix(".app.cinhimbnkkaeohfgghhklpknlkffjgod") || id.contains("youtubemusic") { return false }
            if id.hasSuffix(".app.agimnkijcaahngcdmfeangaknmldooml") || id == "com.google.ios.youtube" { return true }
            if ["com.apple.music", "com.spotify.client", "com.apple.podcasts"].contains(id) { return false }
        }
        if let host = contentItemIdentifier?.host {
            if ["music.youtube.com", "open.spotify.com", "music.apple.com", "soundcloud.com"].contains(host) {
                return false
            }
            if host == "youtube.com" || host.hasSuffix(".youtube.com") || host == "youtu.be" { return true }
        }
        if mediaType == .audio { return false }

        let fileType = (title as NSString?)?.pathExtension.lowercased() ?? ""
        if ["mp3", "m4a", "flac", "aac", "wav", "aiff", "ogg", "opus"].contains(fileType) { return false }
        if ["mp4", "mov", "m4v", "webm", "mkv", "avi", "mpg", "mpeg"].contains(fileType) { return true }
        if parent == "com.apple.tv" { return true }
        // Unlabelled web sessions often supply a landscape or portrait still
        // for video and a square cover or album for music.
        if let size = artworkSize, min(size.width, size.height) > 0 {
            if max(size.width, size.height) > 1.25 * min(size.width, size.height) { return true }
            if artist?.nonblank != nil || album?.nonblank != nil { return false }
        }
        if album?.nonblank != nil { return false }
        let videoPlayers = ["org.videolan.vlc", "com.colliderli.iina", "com.apple.quicktimeplayerx",
                            "io.mpv", "org.mplayerhq.mplayerosx", "com.movist.movist"]
        let browsers = ["com.google.chrome", "com.apple.safari", "com.microsoft.edgemac", "org.mozilla.firefox",
                        "com.brave.browser", "company.thebrowser.browser", "com.vivaldi.vivaldi",
                        "com.operasoftware.opera", "app.zen-browser.zen"]
        return videoPlayers.contains(parent) || browsers.contains { parent == $0 || parent.hasPrefix($0 + ".") }
    }

    struct Event: Decodable {
        let type: String
        let diff: Bool
        let payload: MediaSnapshot
    }

    var duration: Double {
        guard let micros = durationMicros, micros > 0, micros < 1e15 else { return 0 }
        return micros / 1e6
    }

    func position(at epoch: TimeInterval) -> Double {
        guard let elapsedTimeMicros else { return 0 }
        let timestamp = timestampEpochMicros.map { $0 / 1e6 } ?? epoch
        let age = max(0, epoch - timestamp)
        let position = elapsedTimeMicros / 1e6 + (playing == true ? age * rate : 0)
        return max(0, min(position, duration > 0 ? duration : 1e9))
    }

    var rate: Double {
        guard let playbackRate, playbackRate > 0, playbackRate <= 32 else { return 1 }
        return playbackRate
    }

    /// Hash every byte, including the part after a common image file header.
    /// Only this in-process key survives between messages on the reader queue.
    var artworkKey: Int? {
        guard let data = artworkData else { return nil }
        var hasher = Hasher()
        hasher.combine(data.count)
        data.withUnsafeBytes { hasher.combine(bytes: $0) }
        return hasher.finalize()
    }

    func thumbnail() -> CGImage? {
        guard let data = artworkData, data.count < 12_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 256,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }
}

enum MediaCommand: Equatable {
    case send(Int)
    case seek(Double)

    var arguments: [String] {
        switch self {
        case .send(let id): return ["send", String(id)]
        case .seek(let seconds):
            return ["seek", String(Int64((max(0, min(1e9, seconds)) * 1e6).rounded()))]
        }
    }
}

struct MediaItem {
    let bundleID: String
    let processID: Int32?
    let title: String
    let subtitle: String
    let sourceName: String
    let isVideo: Bool
    let artwork: NSImage?
    let playing: Bool
    let duration: Double
    let rate: Double
    let elapsed: TimeInterval
    let received: TimeInterval
    private let commands: Set<Int>?
    private let prohibitsSkip: Bool
    var identity: [String] { [bundleID, title, subtitle] }

    @MainActor
    init?(_ snapshot: MediaSnapshot, image: NSImage? = nil, epoch: TimeInterval = Date().timeIntervalSince1970,
          now: TimeInterval = CACurrentMediaTime()) {
        guard let bundle = snapshot.bundleIdentifier, !bundle.isEmpty, let playing = snapshot.playing else { return nil }
        let source = snapshot.parentApplicationBundleIdentifier?.nonblank ?? bundle
        let app = Self.runningApp(for: source, pid: snapshot.processIdentifier)
        let name: String
        switch source {
        case "com.apple.Music": name = "Apple Music"
        case "com.spotify.client": name = "Spotify"
        case "com.google.Chrome": name = "Google Chrome"
        case "com.apple.Safari": name = "Safari"
        case _ where source.hasPrefix("com.google.Chrome.app."): name = app?.localizedName ?? "Google Chrome"
        default: name = app?.localizedName ?? source.components(separatedBy: ".").last ?? "Now Playing"
        }
        bundleID = source
        processID = snapshot.processIdentifier
        sourceName = name
        title = snapshot.title?.nonblank ?? name
        subtitle = snapshot.artist?.nonblank ?? snapshot.album?.nonblank
            ?? (snapshot.title?.nonblank == nil ? (playing ? "Playing" : "Paused") : name)
        isVideo = snapshot.isVideo(artworkSize: image?.size)
        artwork = image ?? app?.icon
        self.playing = playing
        duration = snapshot.duration
        rate = snapshot.rate
        elapsed = snapshot.position(at: epoch)
        received = now
        commands = snapshot.supportedCommands.map { Set($0.filter { $0.enabled != false }.map(\.id)) }
        prohibitsSkip = snapshot.prohibitsSkip == true
    }

    @MainActor static func runningApp(for bundle: String, pid: Int32?) -> NSRunningApplication? {
        if let pid, pid > 0, let app = NSRunningApplication(processIdentifier: pid),
           app.bundleIdentifier == bundle { return app }
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first { return app }
        if bundle.hasPrefix("com.google.Chrome.") {
            return NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first
        }
        return nil
    }

    func position(at now: TimeInterval) -> Double {
        let value = elapsed + (playing ? max(0, now - received) * rate : 0)
        return duration > 0 ? min(duration, value) : value
    }

    func command(for control: Control, position: Double = 0) -> MediaCommand? {
        func first(_ ids: [Int]) -> MediaCommand? {
            ids.first { commands?.contains($0) ?? true }.map(MediaCommand.send)
        }
        switch control {
        case .playback: return first([2, playing ? 1 : 0])
        case .next: return prohibitsSkip ? nil : first([4, 13])
        case .previous: return prohibitsSkip ? nil : first([5, 12])
        case .timeline:
            guard duration > 0, commands?.contains(24) ?? true else { return nil }
            return .seek(max(0, min(position, duration)))
        default: return nil
        }
    }
}

private extension String {
    var nonblank: String? {
        let value = components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : String(value.prefix(512))
    }
}
