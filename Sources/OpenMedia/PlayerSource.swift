import Foundation
import PlayerBridge

enum PlayerSource: String, CaseIterable {
    case off = "Off"
    case automatic = "Automatic"
    case youtubeMusic = "YouTube Music"
    case custom = "Other app"
    case music = "Apple Music"
    case spotify = "Spotify"

    var bundleID: String? {
        switch self {
        case .off, .automatic, .youtubeMusic, .custom: nil
        case .music: "com.apple.Music"
        case .spotify: "com.spotify.client"
        }
    }

    static let youtubeMusicID = "com.github.th-ch.youtube-music"

    var usesSystemPlayer: Bool { self != .off && bundleID == nil }

    func accepts(_ client: SystemClient, customID: String?) -> Bool {
        switch self {
        case .automatic: true
        case .youtubeMusic: client.matches(Self.youtubeMusicID)
        case .custom: customID.map { !$0.isEmpty && client.matches($0) } ?? false
        default: false
        }
    }
}

enum PlaybackChange {
    case track, play, pause
}

struct TrackTime: Equatable, Sendable {
    let elapsed: Double
    let duration: Double
    let sampled: Date
    let rate: Double

    init?(elapsed: Double?, duration: Double?, sampled: Date = .now, rate: Double = 1) {
        guard let elapsed, let duration, duration.isFinite, duration > 0, duration <= 86400 * 365,
              elapsed.isFinite, elapsed >= 0 else { return nil }
        self.elapsed = min(elapsed, duration)
        self.duration = duration
        self.sampled = sampled
        self.rate = rate.isFinite && (0.1 ... 16).contains(rate) ? rate : 1
    }

    func position(at date: Date, playing: Bool) -> Double {
        min(duration, elapsed + (playing ? max(0, date.timeIntervalSince(sampled)) * rate : 0))
    }
}

struct PlayingTrack: Equatable, Sendable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let playing: Bool
    var artwork: Data?
    var artworkURL: URL?

    var time: TrackTime?
    var client: SystemClient?
    var commands: Set<Int>?
    /// The player gave no title, so `title` holds the app's name.
    var untitled = false

    static let preview = PlayingTrack(
        id: "preview", title: "Midnight Radio", artist: "Sample artist", album: "Night Drive", playing: true,
        time: TrackTime(elapsed: 73, duration: 216)
    )

    func confirmsCoverPress(on previous: PlayingTrack) -> Bool {
        guard client == previous.client, title == previous.title, artist == previous.artist,
              album == previous.album, time?.duration == previous.time?.duration else { return false }
        if client != nil { return playing != previous.playing || id != previous.id }
        return id == previous.id && playing != previous.playing
    }

    func allows(_ action: OMPlayerAction) -> Bool {
        client == nil || (try? SystemPlayer.arguments(action, track: self, position: 0)) != nil
    }

    func needsUpdate(from previous: PlayingTrack?) -> Bool {
        guard var previous, let baseline = previous.time, let sample = time,
              baseline.duration == sample.duration, baseline.rate == sample.rate else { return self != previous }
        let projected = baseline.position(at: sample.sampled, playing: playing)
        let drift = abs(sample.elapsed - projected)
        guard drift <= (playing ? 1 : 0) else { return true }
        previous.time = sample
        return self != previous
    }

    func showsSameTrack(as other: PlayingTrack) -> Bool {
        client == other.client && title == other.title && artist == other.artist && album == other.album
    }

    /// What a banner should say. Unlike `change`, this ignores a new item ID for the same track and tracks that arrive paused.
    func announcement(after previous: PlayingTrack?) -> PlaybackChange? {
        guard let previous, showsSameTrack(as: previous) else { return playing ? .track : nil }
        guard playing != previous.playing else { return nil }
        return playing ? .play : .pause
    }

    func change(from previous: PlayingTrack?) -> PlaybackChange? {
        guard let previous, id == previous.id, title == previous.title, artist == previous.artist,
              album == previous.album else { return .track }
        guard playing != previous.playing else { return nil }
        return playing ? .play : .pause
    }
}
