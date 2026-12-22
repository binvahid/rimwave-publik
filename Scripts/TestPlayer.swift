// Silent, one-minute Now Playing fixture. Run in a separate app bundle so
// macOS reports a distinct bundle identifier to the client under test.
import AppKit
import MediaPlayer

@MainActor
final class TestPlayer {
    enum Action: String { case play, pause, toggle, previous, next, seek }

    let info = MPNowPlayingInfoCenter.default()
    let duration: TimeInterval = 240
    var track = 1
    var playing = true
    var position: TimeInterval = 42
    var timestamp = ProcessInfo.processInfo.systemUptime

    func start() {
        let remote = MPRemoteCommandCenter.shared()
        let commands: [(MPRemoteCommand, Action)] = [
            (remote.playCommand, .play), (remote.pauseCommand, .pause),
            (remote.togglePlayPauseCommand, .toggle),
            (remote.previousTrackCommand, .previous), (remote.nextTrackCommand, .next),
            (remote.changePlaybackPositionCommand, .seek)
        ]
        for (command, action) in commands {
            command.isEnabled = true
            command.addTarget { [self] event in
                let target = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime
                if action == .seek && target?.isFinite != true { return .commandFailed }
                DispatchQueue.main.async { self.handle(action, target: target) }
                return .success
            }
        }
        publish("ready")
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [self] in
            info.playbackState = .stopped
            info.nowPlayingInfo = nil
            NSApp.terminate(nil)
        }
    }

    func handle(_ action: Action, target: TimeInterval?) {
        let now = ProcessInfo.processInfo.systemUptime
        if playing { position = min(duration, position + now - timestamp) }
        timestamp = now
        switch action {
        case .play: playing = true
        case .pause: playing = false
        case .toggle: playing.toggle()
        case .previous, .next:
            track = (track + (action == .next ? 1 : 2)) % 3
            position = 0
        case .seek:
            if let target { position = min(duration, max(0, target)) }
        }
        publish(action.rawValue)
    }

    func publish(_ event: String) {
        let title = "Silent Track \(track + 1)"
        info.nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: "Rimwave Test Player",
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue
        ]
        info.playbackState = playing ? .playing : .paused
        let line = "\(event) title=\(title) playing=\(playing) elapsed=\(position)\n"
        FileHandle.standardOutput.write(Data(line.utf8))
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
DispatchQueue.main.async { TestPlayer().start() }
app.run()
