import AppKit
@testable import OpenMedia
import PlayerBridge
import Testing

private actor FakePlayer {
    var actions = [OMPlayerAction]()
    var permissions = [Bool]()
    private var current: PlayingTrack? = .preview

    func set(_ track: PlayingTrack?) { current = track }

    func nextTrack() {
        current = PlayingTrack(id: "next", title: "Next", artist: "", album: "", playing: true)
    }

    func pause() {
        guard let track = current else { return }
        current = PlayingTrack(id: track.id, title: track.title, artist: track.artist, album: track.album, playing: false)
    }

    func perform(_ action: OMPlayerAction, ask: Bool) -> PlayingTrack? {
        actions.append(action)
        permissions.append(ask)
        return action == .read ? current : nil
    }
}

@MainActor
struct PlaybackTests {
    @Test func progressIsBoundedAndDoesNotTriggerReveals() throws {
        let date = Date()
        let time = try #require(TrackTime(elapsed: 48, duration: 50, sampled: date))
        #expect(time.position(at: date.addingTimeInterval(10), playing: true) == 50)
        #expect(time.position(at: date.addingTimeInterval(10), playing: false) == 48)
        #expect(TrackTime(elapsed: .nan, duration: 50) == nil)
        #expect(TrackTime(elapsed: 0, duration: 0) == nil)
        var item = PlayingTrack.preview
        item.time = time
        item.artwork = Data([1])
        #expect(item.change(from: .preview) == nil)
        #expect(item.change(from: nil) == .track)
        let paused = PlayingTrack(id: item.id, title: item.title, artist: item.artist, album: item.album, playing: false)
        #expect(paused.change(from: item) == .pause)
        #expect(item.change(from: paused) == .play)
    }

    @Test func bannersIgnoreBriefInterruptionsAndReissuedIDs() async throws {
        let fake = FakePlayer()
        let player = PlaybackController(settleDelay: .milliseconds(400), resolve: { _ in 12 }, perform: { action, _, _, _, _, ask in
            await fake.perform(action, ask: ask)
        })
        defer { player.select(.off) }
        var shown = [PlaybackChange]()
        player.onReveal = { shown.append($0) }
        func publish(_ track: PlayingTrack?) async throws {
            await fake.set(track)
            player.connect()
            try await wait { !player.sending && player.track?.id == track?.id && player.track?.playing == track?.playing }
        }
        func item(_ id: String, _ title: String = "Clip", playing: Bool) -> PlayingTrack {
            PlayingTrack(id: id, title: title, artist: "", album: "", playing: playing)
        }
        await fake.set(item("1", playing: false))
        player.select(.music)
        try await wait { player.track != nil }
        try await Task.sleep(for: .milliseconds(600))
        #expect(shown.isEmpty)
        try await publish(item("1", playing: true))
        try await wait { shown == [.track] }
        try await publish(item("1", playing: false))
        try await publish(item("2", playing: true))
        try await publish(nil)
        try await publish(item("3", playing: true))
        try await Task.sleep(for: .milliseconds(600))
        #expect(shown == [.track])
        try await publish(item("3", playing: false))
        try await wait { shown == [.track, .pause] }
        try await publish(item("4", "Next", playing: true))
        try await wait { shown == [.track, .pause, .track] }
    }

    @Test func timelinePublishesDiscontinuitiesButNotNormalClockTicks() {
        var baseline = PlayingTrack.preview
        let now = Date()
        baseline.time = TrackTime(elapsed: 10, duration: 60, sampled: now)
        var sample = baseline
        sample.time = TrackTime(elapsed: 12.2, duration: 60, sampled: now.addingTimeInterval(2))
        #expect(!sample.needsUpdate(from: baseline))
        sample.artwork = Data([1])
        #expect(sample.needsUpdate(from: baseline))
        sample.artwork = nil
        sample.time = TrackTime(elapsed: 20, duration: 60, sampled: now.addingTimeInterval(2))
        #expect(sample.needsUpdate(from: baseline))
        sample.time = nil
        #expect(sample.needsUpdate(from: baseline))
        #expect(baseline.needsUpdate(from: sample))
    }

    @Test func scrubValidatesTrackProcessAndRangeBeforeSending() async throws {
        var running: pid_t = 12
        let fake = FakePlayer()
        let player = PlaybackController(resolve: { _ in running }, perform: { action, _, _, id, position, ask in
            if action == .seekTo {
                #expect(position == 12 && id == PlayingTrack.preview.id && !ask)
            }
            return await fake.perform(action, ask: ask)
        })
        defer { player.select(.off) }
        player.select(.music)
        try await wait { player.track != nil }
        player.seek(to: 12, trackID: "stale")
        for value in [Double.nan, -1, 10000] { player.seek(to: value, trackID: PlayingTrack.preview.id) }
        running = 15
        player.seek(to: 12, trackID: PlayingTrack.preview.id)
        #expect(!player.sending)
        running = 12
        player.seek(to: 12, trackID: PlayingTrack.preview.id)
        try await wait { !player.sending }
        #expect(await fake.actions == [.read, .seekTo, .read])
    }

    @Test func menuOnlyControlsTheTrackShownAtOpen() async throws {
        _ = NSApplication.shared
        let fake = FakePlayer()
        let player = PlaybackController(resolve: { _ in 12 }, perform: { action, _, _, _, _, ask in
            await fake.perform(action, ask: ask)
        })
        defer { player.select(.off) }
        let status = StatusMenuController(
            audio: AudioController(backend: StubBackend()) { _, _ in }, playback: player,
            inputWarning: { nil }, settings: { _ in }, quit: {}
        )
        let menu = status.menu
        let tag = StatusMenuCommand.playPause.rawValue
        status.menuNeedsUpdate(menu)
        #expect(menu.item(withTag: tag) == nil)
        player.select(.music)
        try await wait { player.track != nil }
        status.menuNeedsUpdate(menu)
        let pause = try #require(menu.item(withTag: tag))
        #expect(pause.title == "Pause")
        await fake.nextTrack()
        player.connect()
        try await wait { player.track?.id == "next" }
        menu.performActionForItem(at: menu.index(of: pause))
        #expect(!player.sending)
        status.menuNeedsUpdate(menu)
        let current = try #require(menu.item(withTag: tag))
        menu.performActionForItem(at: menu.index(of: current))
        try await wait { !player.sending }
        #expect(await fake.actions == [.read, .read, .read, .playPause, .read])
    }

    @Test func stalePauseDoesNotResumeOrToggleAReplacementTrackBetweenPolls() async throws {
        let fake = FakePlayer()
        let player = PlaybackController(resolve: { _ in 12 }, perform: { action, _, _, _, _, ask in
            await fake.perform(action, ask: ask)
        })
        defer { player.select(.off) }
        player.select(.music)
        try await wait { player.track != nil }
        await fake.nextTrack()
        player.send(.playPause)
        try await wait { !player.sending }
        #expect(player.track?.id == "next")
        await fake.pause()
        player.send(.playPause)
        try await wait { !player.sending }
        #expect(player.track?.playing == false)
        #expect(await fake.actions.allSatisfy { $0 == .read })
        #expect(await !fake.permissions.contains(true))
    }

    @Test func commandsTargetOnlyTheObservedProcess() async throws {
        var running: pid_t = 12
        let fake = FakePlayer()
        let player = PlaybackController(resolve: { _ in running }, perform: { action, _, _, _, _, ask in
            await fake.perform(action, ask: ask)
        })
        defer { player.select(.off) }
        #expect(await fake.actions.isEmpty)
        player.select(.music)
        try await wait { player.track != nil }
        running = 15
        player.send(.next)
        #expect(await fake.actions == [.read])
        running = 12
        player.send(.playPause)
        try await wait { !player.sending }
        #expect(await fake.actions == [.read, .read, .playPause, .read])
        #expect(await !fake.permissions.contains(true))
        player.select(.off)
        #expect(player.track == nil)
        player.send(.next)
        #expect(await fake.actions.count == 4)
    }

    @Test func deniedPermissionRequiresExplicitReconnect() async throws {
        let player = PlaybackController(resolve: { _ in 12 }, perform: { _, _, _, _, _, ask in
            guard ask else { throw NSError(domain: NSOSStatusErrorDomain, code: -1744) }
            return .preview
        })
        defer { player.select(.off) }
        player.select(.spotify)
        try await wait { player.needsAccess }
        #expect(player.track == nil)
        player.connect()
        try await wait { player.track != nil }
        #expect(!player.needsAccess)
    }

    @Test func temporaryPlayerExitDoesNotRequireReconnect() async throws {
        let fake = FakePlayer()
        let player = PlaybackController(resolve: { _ in 12 }, perform: { action, _, _, _, _, ask in
            let item = await fake.perform(action, ask: ask)
            if await fake.actions.count == 1 {
                throw NSError(domain: NSOSStatusErrorDomain, code: -600)
            }
            return item
        })
        defer { player.select(.off) }
        player.select(.music)
        try await wait { player.message.hasPrefix("Waiting for") }
        try await Task.sleep(for: .seconds(2))
        try await wait { player.track != nil }
        #expect(await !fake.permissions.contains(true))
    }

    @Test func unsupportedTrackActionKeepsThePlayerAndChecksTrackIdentity() async throws {
        let fake = FakePlayer()
        let player = PlaybackController(resolve: { _ in 12 }, perform: { action, _, _, id, _, ask in
            if action == .seekForward {
                #expect(id == PlayingTrack.preview.id)
                #expect(!ask)
                throw NSError(domain: NSOSStatusErrorDomain, code: -1708)
            }
            return await fake.perform(action, ask: ask)
        })
        defer { player.select(.off) }
        player.select(.music)
        try await wait { player.track != nil }
        player.send(.seekForward)
        try await wait { player.commandError != nil && !player.sending }
        #expect(player.track == .preview)
        await fake.nextTrack()
        player.connect()
        try await wait { player.track?.id == "next" }
        #expect(player.commandError == nil)
    }

    @Test func spotifyDownloadsRequireOptInAndDisablingClearsTheCover() async throws {
        let cover = try #require(URL(string: "https://i.scdn.co/image/0123456789abcdef01234567"))
        let item = PlayingTrack(id: "1", title: "Test", artist: "", album: "", playing: true, artworkURL: cover)
        let fake = FakePlayer()
        let player = PlaybackController(coverRetryDelay: .milliseconds(5), download: { _ in
            _ = await fake.perform(.read, ask: false)
            return await fake.actions.count == 1 ? nil : Data([1])
        }, resolve: { _ in 12 }, perform: { _, _, _, _, _, _ in item })
        defer { player.select(.off) }
        player.select(.spotify)
        try await wait { player.track != nil }
        #expect(await fake.actions.isEmpty)
        player.allowSpotifyArtwork(true)
        try await wait { player.track?.artwork != nil }
        player.allowSpotifyArtwork(false)
        #expect(player.track?.artwork == nil)
        #expect(await fake.actions == [.read, .read])
    }

    @Test func artworkRejectsNonSpotifyURLsAndCredentials() throws {
        let path = "/image/0123456789abcdef01234567"
        for prefix in ["http://i.scdn.co", "https://i.scdn.co.example", "https://i.scdn.co:444", "https://user@i.scdn.co"] {
            #expect(try !SpotifyArtwork.allowed(#require(URL(string: prefix + path))))
        }
        #expect(try !SpotifyArtwork.allowed(#require(URL(string: "https://i.scdn.co" + path + "?q=1"))))
    }

    private func wait(until done: () -> Bool) async throws {
        for _ in 0 ..< 100 where !done() {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(done())
    }
}
