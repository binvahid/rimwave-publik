import AppKit

/// Frame JSON lines without assuming a pipe read is a complete event. Base64
/// covers can span dozens of reads. Drop oversized records until the next LF.
struct EventReader {
    private var pending = Data()
    private var discarding = false
    private let decoder = JSONDecoder()
    var limit = 16 * 1024 * 1024

    mutating func read(_ data: Data, consume: (MediaSnapshot) -> Void) {
        var start = data.startIndex
        while start < data.endIndex {
            let end = data[start...].firstIndex(of: 10) ?? data.endIndex
            if pending.count + end - start > limit {
                pending = Data()
                discarding = true
            }
            if !discarding { pending.append(data[start..<end]) }
            guard end < data.endIndex else { break }
            if !discarding, let event = try? decoder.decode(MediaSnapshot.Event.self, from: pending),
               event.type == "data", !event.diff {
                consume(event.payload)
            }
            // A single large base64 cover shouldn't set the buffer size for the whole session.
            pending.removeAll(keepingCapacity: pending.count <= 256 * 1024)
            discarding = false
            start = end + 1
        }
    }
}

@MainActor
final class NowPlaying {
    var onChange: ((MediaItem?) -> Void)?
    var onError: ((String) -> Void)?
    private var stream: Process?
    private var artwork: NSImage?
    private var sending: Process?
    private var retry: DispatchWorkItem?
    private var delay = 1.0

    private func adapter(_ args: [String]) throws -> Process {
        guard let script = Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl"),
              let framework = Bundle.main.privateFrameworksURL?.appendingPathComponent("MediaRemoteAdapter.framework"),
              FileManager.default.fileExists(atPath: framework.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [script.path, framework.path] + args
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        return p
    }

    func start() {
        stop()
        do {
            let process = try adapter(["stream", "--micros", "--no-diff", "--allow-missing-title", "--debounce=75"])
            let pipe = Pipe()
            process.standardOutput = pipe
            try process.run()
            stream = process
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let input = pipe.fileHandleForReading
                var reader = EventReader()
                var lastArtworkKey: Int?
                while true {
                    let done = autoreleasepool {
                        let data = input.availableData
                        if data.isEmpty { return true }
                        reader.read(data) { snapshot in
                            let key = snapshot.artworkKey
                            let changed = key != lastArtworkKey
                            lastArtworkKey = key
                            let cover = changed ? snapshot.thumbnail() : nil
                            var metadata = snapshot
                            metadata.artworkData = nil
                            DispatchQueue.main.async { [weak self, metadata] in
                                guard let self, self.stream === process else { return }
                                self.delay = 1
                                // Reuse the same NSImage and its cached palette on progress updates.
                                if changed { self.artwork = cover.map { NSImage(cgImage: $0, size: .zero) } }
                                self.onChange?(MediaItem(metadata, image: self.artwork))
                            }
                        }
                        return false
                    }
                    if done { break }
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.stream === process else { return }
                    self.stream = nil
                    self.artwork = nil
                    self.onChange?(nil)
                    self.onError?("Connection lost · Reconnecting…")
                    let work = DispatchWorkItem { [weak self] in self?.start() }
                    self.retry = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + self.delay, execute: work)
                    self.delay = min(30, self.delay * 2)
                }
            }
        } catch {
            onChange?(nil)
            onError?("Now Playing unavailable · Rebuild Rimwave Publik.app")
        }
    }

    func stop() {
        artwork = nil
        retry?.cancel()
        retry = nil
        if let stream, stream.isRunning { stream.terminate() }
        stream = nil
        if let sending, sending.isRunning { sending.terminate() }
        sending = nil
    }

    /// The stream remains authoritative. Never invent a pause, skip or new
    /// track locally if the active application rejects a remote command.
    func send(_ command: MediaCommand) {
        guard stream?.isRunning == true, sending == nil else { return }
        do {
            let process = try adapter(command.arguments)
            process.terminationHandler = { [weak self] process in
                DispatchQueue.main.async {
                    guard let self, self.sending === process else { return }
                    self.sending = nil
                    if process.terminationStatus != 0 {
                        self.onError?("Player declined control · Refresh Now Playing")
                    }
                }
            }
            try process.run()
            sending = process
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self, weak process] in
                if let process, self?.sending === process, process.isRunning { process.terminate() }
            }
        } catch {
            onError?("Control unavailable · Refresh Now Playing")
        }
    }
}
