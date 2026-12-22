import AppKit
import Combine
import PlayerBridge

@MainActor
final class PlaybackController: ObservableObject {
    typealias Perform = @Sendable (OMPlayerAction, PlayerSource, pid_t, String, Double, Bool) async throws -> PlayingTrack?
    typealias Stream = @Sendable ([String]) throws -> AsyncThrowingStream<Data, Error>
    @Published private(set) var track: PlayingTrack?
    @Published private(set) var message = "Now Playing is off."
    @Published private(set) var needsAccess = false
    @Published private(set) var sending = false
    @Published private(set) var commandError: String?
    @Published private(set) var source = PlayerSource.off
    private var customID: String?
    private var followsApp = false
    private var following: Task<Void, Never>?
    private let stream: Stream
    private let reconnectDelay: Duration
    private let followInterval: Duration
    private var systemCommand: Task<Void, Never>?
    private(set) var pid: pid_t?
    private var downloadsEnabled = false
    private var coverTask: Task<Void, Never>?
    private var requestedCover: URL?
    private let download: @Sendable (URL) async -> Data?
    private let coverRetryDelay: Duration
    private var artworkRetry = ContinuousClock.now
    private var task: Task<Void, Never>?
    private let perform: Perform
    private let resolve: (PlayerSource) -> pid_t?
    private let settleDelay: Duration
    private let settling = Countdown()
    private let songGap: Duration
    private let ending = Countdown()
    private let borrowedCover = Countdown()
    private var announced: PlayingTrack?
    var onChange: (() -> Void)?
    var onReveal: ((PlaybackChange) -> Void)?
    var onClear: (() -> Void)?

    init(
        coverRetryDelay: Duration = .seconds(30),
        settleDelay: Duration = .milliseconds(500),
        songGap: Duration = .seconds(5),
        reconnectDelay: Duration = .seconds(1),
        followInterval: Duration = .seconds(3),
        stream: @escaping Stream = { try PlayerAdapter.run($0) },
        download: @escaping @Sendable (URL) async -> Data? = { await SpotifyArtwork.download($0) },
        resolve: @escaping (PlayerSource) -> pid_t? = PlayerConnection.process,
        perform: @escaping Perform = PlayerConnection.run
    ) {
        self.coverRetryDelay = coverRetryDelay
        self.settleDelay = settleDelay
        self.songGap = songGap
        self.reconnectDelay = reconnectDelay
        self.followInterval = followInterval
        self.stream = stream
        self.download = download
        self.resolve = resolve
        self.perform = perform
    }

    func select(_ newSource: PlayerSource, customBundleID: String? = nil, followsApp: Bool = false) {
        let filter = newSource == .custom ? customBundleID : nil
        let follows = followsApp && [.custom, .youtubeMusic].contains(newSource)
        guard source != newSource || customID != filter || self.followsApp != follows else { return }
        task?.cancel()
        stopFollowing()
        self.followsApp = follows
        systemCommand?.cancel()
        customID = filter
        source = newSource
        clear()
        needsAccess = false
        sending = false
        message = source == .off ? "Now Playing is off." : "Looking for \(source.rawValue)…"
        if source.usesSystemPlayer {
            observeSystem()
        } else if source != .off {
            observe()
        }
    }

    func connect() {
        guard source != .off, !sending else { return }
        if source.usesSystemPlayer { observeSystem() } else { observe(ask: true) }
    }

    func send(_ action: OMPlayerAction) {
        guard action != .read, action != .seekTo, let pid, let track, !sending else { return }
        if source.usesSystemPlayer {
            sendSystem(action, expected: track)
        } else if resolve(source) == pid {
            observe(command: action, expectedPID: pid)
        }
    }

    func seek(to position: Double, trackID: String) {
        guard let pid, !sending, let track, track.id == trackID,
              let time = track.time, position.isFinite, (0 ... time.duration).contains(position) else { return }
        if source.usesSystemPlayer {
            sendSystem(.seekTo, expected: track, position: position)
        } else if resolve(source) == pid {
            observe(command: .seekTo, expectedPID: pid, position: position)
        }
    }

    func allowSpotifyArtwork(_ allowed: Bool) {
        guard allowed != downloadsEnabled else { return }
        downloadsEnabled = allowed
        if !allowed, source == .spotify {
            track?.artwork = nil
        }
        updateCover()
    }

    private func updateCover() {
        let url = downloadsEnabled && source == .spotify ? track?.artworkURL : nil
        guard url != requestedCover else { return }
        cancelCover()
        guard let url, SpotifyArtwork.allowed(url), let id = track?.id else { return }
        requestedCover = url
        coverTask = Task { [weak self, download, coverRetryDelay] in
            for attempt in 0 ..< 2 {
                if attempt > 0 {
                    do { try await Task.sleep(for: coverRetryDelay) } catch { return }
                }
                guard !Task.isCancelled else { return }
                if let bytes = await download(url) {
                    guard let self, !Task.isCancelled, downloadsEnabled, source == .spotify,
                          requestedCover == url, track?.id == id else { return }
                    track?.artwork = bytes
                    return
                }
            }
        }
    }

    private func cancelCover() {
        coverTask?.cancel()
        coverTask = nil
        requestedCover = nil
    }

    private func clear() {
        if source.usesSystemPlayer {
            systemCommand?.cancel()
            sending = false
        }
        commandError = nil
        cancelCover()
        ending.cancel()
        borrowedCover.cancel()
        pid = nil
        track = nil
        onClear?()
        announceWhenSettled()
    }

    private func performCommand(_ action: OMPlayerAction, pid: pid_t, position: Double) async throws {
        guard let track else { return }
        if action == .playPause {
            // The player can change between polls. Never turn a stale Pause into Play.
            guard let live = try await perform(.read, source, pid, track.id, 0, false),
                  !Task.isCancelled, resolve(source) == pid, live.change(from: track) == nil else { return }
        }
        _ = try await perform(action, source, pid, track.id, position, false)
    }

    private func observe(ask: Bool = false, command: OMPlayerAction = .read, expectedPID: pid_t? = nil, position: Double = 0) {
        task?.cancel()
        sending = command != .read || ask
        task = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            if let expectedPID, resolve(source) == expectedPID {
                commandError = nil
                do {
                    try await performCommand(command, pid: expectedPID, position: position)
                } catch {
                    guard !Task.isCancelled else { return }
                    if [-1708, -10006].contains((error as NSError).code) {
                        commandError = "This player does not allow that command for the current track."
                    } else if !handle(error) {
                        return
                    }
                }
            }
            var requestAccess = ask
            while !Task.isCancelled {
                let keepPolling = await refresh(ask: requestAccess)
                guard !Task.isCancelled else { return }
                requestAccess = false
                sending = false
                guard keepPolling else { return }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }

    private func refresh(ask: Bool) async -> Bool {
        guard let running = resolve(source) else {
            if track != nil {
                clear()
            }
            message = "Open \(source.rawValue) and play a track."
            return true
        }
        do {
            let previous = running == pid ? track : nil
            let retryArtwork = source == .music && previous?.artwork == nil && ContinuousClock.now >= artworkRetry
            let next = try await perform(.read, source, running, retryArtwork ? "" : previous?.id ?? "", 0, ask)
            guard !Task.isCancelled, resolve(source) == running else { return true }
            needsAccess = false
            if let next {
                let current = running == pid ? track : nil
                pid = running
                update(next, previous: current, retryArtwork: retryArtwork)
            } else {
                if track != nil {
                    clear()
                }
                message = "No track in \(source.rawValue)."
            }
            return true
        } catch {
            guard !Task.isCancelled else { return false }
            return handle(error)
        }
    }

    private func update(_ item: PlayingTrack, previous: PlayingTrack?, retryArtwork: Bool) {
        var next = item
        if previous?.id == next.id, previous?.artworkURL == next.artworkURL, next.artwork == nil {
            next.artwork = previous?.artwork
        }
        if retryArtwork || previous?.id != next.id {
            artworkRetry = .now + .seconds(30)
        }
        let status = next.playing ? "Playing" : "Paused"
        if message != status { message = status }
        guard next.needsUpdate(from: previous) else { return }
        if previous?.id != next.id {
            commandError = nil
            cancelCover()
        }
        track = next
        updateCover()
        if next.change(from: previous) != nil {
            onChange?()
            announceWhenSettled()
        }
    }

    private func handle(_ error: Error) -> Bool {
        clear()
        sending = false
        let code = (error as NSError).code
        needsAccess = code == -1743 || code == -1744
        if [-600, -609, -1712, -1728].contains(code) {
            message = "Waiting for \(source.rawValue) to respond…"
            return true
        }
        AppDiagnostic.record("Player connection failed (code \(code))")
        message = needsAccess
            ? "Allow OpenMedia to control \(source.rawValue) in System Settings › Privacy & Security › Automation."
            : "\(source.rawValue) did not respond. Open the player and reconnect."
        return false
    }
}

extension PlaybackController {
    /// Browsers can report a pause and a resume about 100 ms apart when a clip repeats. Announce only what lasts.
    private func announceWhenSettled() {
        settling.start(settleDelay) { [weak self] in
            guard let self else { return }
            let previous = announced
            // Forget a new track that arrives paused, so its first play still counts as a track change.
            announced = track.flatMap { item in
                item.playing || previous.map(item.showsSameTrack) == true ? item : nil
            }
            if let change = track?.announcement(after: previous) { onReveal?(change) }
        }
    }

    var activeBundleID: String? { track?.client?.parent ?? track?.client?.bundle ?? source.bundleID }

    private func observeSystem() {
        task?.cancel()
        stopFollowing()
        guard source != .custom || customID?.isEmpty == false else {
            message = "Choose an app that publishes to Now Playing."
            return
        }
        message = "Waiting for macOS Now Playing."
        task = Task { [weak self, stream, reconnectDelay] in
            var failures = 0
            while !Task.isCancelled {
                let started = ContinuousClock.now
                do {
                    for try await data in try stream(PlayerAdapter.updates) {
                        let next = try await SystemPlayer.decodeUpdate(data)
                        guard !Task.isCancelled else { return }
                        self?.receiveUpdate(next)
                    }
                } catch {}
                guard !Task.isCancelled else { return }
                failures = .now - started > .seconds(30) ? 1 : failures + 1
                self?.systemPlayerStopped(clearing: failures > 1)
                // Double the wait up to 30 seconds, so a broken helper can't restart in a tight loop.
                do { try await Task.sleep(for: min(.seconds(30), reconnectDelay * (1 << min(failures - 1, 5)))) } catch { return }
            }
        }
    }

    private func systemPlayerStopped(clearing: Bool) {
        AppDiagnostic.record("Now Playing helper stopped. Reconnecting.")
        if clearing, track != nil { clear() }
        message = "macOS Now Playing stopped. Reconnecting…"
    }

    private func receiveUpdate(_ active: PlayingTrack?) {
        let next = active.flatMap { $0.client.map { source.accepts($0, customID: customID) } == true ? $0 : nil }
        if next == nil, followsApp, let id = source == .custom ? customID : PlayerSource.youtubeMusicID { return follow(id) }
        stopFollowing()
        // Another app took over, so there is no gap to wait for.
        if next == nil, active != nil { showNothing() } else { show(next) }
    }

    private func show(_ next: PlayingTrack?) {
        // An app can register a player before it plays anything. Without a title, wait until it does.
        if var next, let client = next.client, next.playing || !next.untitled || client == track?.client {
            ending.cancel()
            let previous = track
            if next.artwork != nil {
                borrowedCover.cancel()
            } else if let previous, previous.artwork != nil, previous.id != next.id {
                // The cover often arrives half a second after the song. Keep the last one instead of flashing a placeholder.
                next.artwork = previous.artwork
                if !borrowedCover.running { borrowedCover.start(.milliseconds(1500)) { [weak self] in self?.track?.artwork = nil } }
            }
            if next.change(from: previous) != nil {
                systemCommand?.cancel()
                sending = false
                commandError = nil
            }
            pid = client.pid
            update(next, previous: previous, retryArtwork: false)
        } else if let client = track?.client, SystemPlayer.exists(client) {
            // Browsers leave Now Playing for up to a few seconds between songs. Keep the last one until the next arrives.
            if !ending.running { ending.start(songGap) { [weak self] in self?.showNothing() } }
        } else {
            showNothing()
        }
    }

    private func showNothing() {
        if track != nil { clear() }
        message = source == .automatic ? "Nothing is playing." : "Waiting for this app to become the active player."
    }

    /// Reads the chosen app directly while macOS treats another app as the active player.
    private func follow(_ id: String) {
        guard following == nil else { return }
        if track != nil { track?.commands = [] }
        following = Task { [weak self, stream, followInterval] in
            while !Task.isCancelled {
                do {
                    let running = !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
                    let next = running ? try await SystemPlayer.readApp(id, current: self?.track, stream: stream) : nil
                    guard !Task.isCancelled else { return }
                    self?.show(next)
                } catch {} // Keep the last reading. The next one may succeed.
                do { try await Task.sleep(for: followInterval) } catch { return }
            }
        }
    }

    private func stopFollowing() {
        following?.cancel()
        following = nil
    }

    private func sendSystem(_ action: OMPlayerAction, expected: PlayingTrack, position: Double = 0) {
        sending = true
        commandError = nil
        systemCommand = Task { [weak self] in
            do {
                try await SystemPlayer.send(action, expected: expected, position: position)
            } catch {
                guard !Task.isCancelled else { return }
                self?.commandError = "The player changed or doesn’t support this control."
            }
            if !Task.isCancelled { self?.sending = false }
        }
    }
}
