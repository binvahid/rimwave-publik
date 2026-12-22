import AppKit

/// Timeline shared by the live island and the deterministic offline renderer.
/// Sample tracks are only used by the preview generator and tests.
struct PlaybackState {
    struct Track {
        let title: String
        let artist: String
        let duration: TimeInterval
    }

    static let tracks = [
        Track(title: "Afterglow", artist: "August Coast", duration: 226),
        Track(title: "Night Swim", artist: "Luna Bay", duration: 192),
        Track(title: "In Bloom", artist: "The Sunday Hours", duration: 257)
    ]

    let isLive: Bool
    private(set) var live: MediaItem?
    private(set) var previousLive: MediaItem?
    private(set) var index = 0
    var playing: Bool
    private(set) var elapsed: TimeInterval
    private var stars: Set<Int> = []

    init(isLive: Bool = false) {
        self.isLive = isLive
        playing = !isLive
        elapsed = isLive ? 0 : 83
    }

    var track: Track {
        guard isLive else { return Self.tracks[index] }
        return Track(title: live?.title ?? "Nothing Playing", artist: live?.subtitle ?? "",
                     duration: live?.duration ?? 0)
    }
    var progress: CGFloat { track.duration > 0 ? (elapsed / track.duration).unit : 0 }
    var starred: Bool { stars.contains(index) }

    func supports(_ control: Control) -> Bool {
        guard isLive else { return true }
        switch control {
        case .options, .body, .page: return true
        case .star: return live != nil
        default: return live?.command(for: control) != nil
        }
    }

    mutating func receive(_ item: MediaItem?, scrubbing: Bool) {
        let changed = live?.identity != item?.identity
        if changed { previousLive = item == nil ? nil : live }
        live = item
        playing = item?.playing ?? false
        if !scrubbing || changed { elapsed = item?.elapsed ?? 0 }
    }

    mutating func finishTrackChange() { previousLive = nil }

    mutating func toggleStar() {
        if starred { stars.remove(index) } else { stars.insert(index) }
    }

    mutating func skip(_ direction: Int) {
        let count = Self.tracks.count
        index = (index + direction % count + count) % count
        elapsed = 0
    }

    mutating func seek(_ fraction: CGFloat) { elapsed = track.duration * fraction.unit }

    mutating func advance(dt: TimeInterval, now: TimeInterval = CACurrentMediaTime()) {
        if let live {
            elapsed = live.position(at: now)
            return
        }
        guard playing && !isLive else { return }
        elapsed += dt
        if elapsed >= track.duration { skip(1) }
    }
}
