import AppKit
import PlayerBridge

extension PlaybackController {
    typealias Perform = @Sendable (OMPlayerAction, PlayerSource, pid_t, String, Double, Bool) async throws -> PlayingTrack?
    typealias Stream = @Sendable ([String]) throws -> AsyncThrowingStream<Data, Error>
}

actor PlayerConnection {
    private static let shared = PlayerConnection()

    static func process(_ source: PlayerSource) -> pid_t? {
        source.bundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first?.processIdentifier }
    }

    static let run: PlaybackController.Perform = { action, source, pid, previous, position, ask in
        try await shared.perform(action, source: source, pid: pid, track: (previous, position), ask: ask)
    }

    func perform(
        _ action: OMPlayerAction, source: PlayerSource, pid: pid_t, track: (id: String, position: Double), ask: Bool
    ) async throws -> PlayingTrack? {
        try Task.checkCancellation()
        guard let id = source.bundleID, NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == id else {
            throw NSError(domain: NSOSStatusErrorDomain, code: -600)
        }
        let result = try OMPlayerBridge.perform(action, pid: pid, previousTrack: track.id, position: track.position, askAccess: ask)
        guard let title = result["title"] as? String, let identity = result["id"] as? String else { return nil }
        return PlayingTrack(
            id: identity, title: title, artist: result["artist"] as? String ?? "", album: result["album"] as? String ?? "",
            playing: result["playing"] as? Bool ?? false, artwork: (result["artwork"] as? Data).flatMap(SpotifyArtwork.thumbnail),
            artworkURL: (result["artworkURL"] as? String).flatMap(URL.init(string:)),
            time: TrackTime(elapsed: result["elapsed"] as? Double, duration: result["duration"] as? Double)
        )
    }
}
