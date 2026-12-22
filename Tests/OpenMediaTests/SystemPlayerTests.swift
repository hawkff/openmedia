import AppKit
@testable import OpenMedia
import PlayerBridge
import Testing

private final class Runs: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func next() -> Int { lock.withLock { value += 1; return value } }
}

struct SystemPlayerTests {
    private let metadata = #"""
    {"processIdentifier":42,"bundleIdentifier":"test.helper","parentApplicationBundleIdentifier":"test.player",
     "title":"Track","artist":"Artist","album":"Album","playing":true,"durationMicros":91000000,"elapsedTimeMicros":12500000,
     "supportedCommands":[{"id":1,"enabled":true},{"id":4,"enabled":false},{"id":5,"enabled":true}]}
    """#

    @Test func activeClientMatchesByParentOrBundleAndCannotLeakIntoOtherFilters() throws {
        let data = Data(metadata.utf8)
        let event = Data(#"{"type":"data","diff":false,"payload":\#(metadata)}"#.utf8)
        let live = try #require(try SystemPlayer.decode(data, event: false, source: .automatic, customID: nil))
        #expect(live.client?.pid == 42 && live.time?.duration == 91 && live.time?.elapsed == 12.5)
        for identifier in ["test.player", "test.helper"] {
            let item = try SystemPlayer.decode(event, event: true, source: .custom, customID: identifier)
            #expect(item?.id == live.id)
        }
        let desktop = Data(metadata.replacingOccurrences(of: "test.player", with: "com.github.th-ch.youtube-music").utf8)
        #expect(try SystemPlayer.decode(desktop, event: false, source: .youtubeMusic, customID: nil) != nil)
        #expect(try SystemPlayer.decode(event, event: true, source: .youtubeMusic, customID: nil) == nil)
        #expect(try SystemPlayer.decode(event, event: true, source: .custom, customID: "another.app") == nil)
        #expect(try SystemPlayer.decode(data, event: false, source: .music, customID: nil) == nil)
        let changed = Data(metadata.replacingOccurrences(of: "test.player", with: "test.browser").utf8)
        #expect(try SystemPlayer.decode(changed, event: false, source: .youtubeMusic, customID: nil) == nil)
        let browser = try SystemPlayer.decode(changed, event: false, source: .automatic, customID: nil)
        #expect(browser?.id != live.id)
        #expect(browser?.change(from: live) == .track)
    }

    @Test func playersWithoutABundleIdentifierShowOnlyInAutomatic() throws {
        let bare = Data(#"{"processIdentifier":7,"title":"Clip","playing":true,"supportedCommands":[{"id":1,"enabled":true}]}"#.utf8)
        let item = try #require(try SystemPlayer.decode(bare, event: false, source: .automatic, customID: nil))
        #expect(item.client == SystemClient(pid: 7, bundle: nil, parent: nil) && item.allows(.playPause))
        #expect(try SystemPlayer.decode(bare, event: false, source: .youtubeMusic, customID: nil) == nil)
        #expect(try SystemPlayer.decode(bare, event: false, source: .custom, customID: "test.player") == nil)
        let empty = #"{"processIdentifier":7,"bundleIdentifier":"","parentApplicationBundleIdentifier":"","title":"Clip","playing":true}"#
        #expect(try SystemPlayer.decode(Data(empty.utf8), event: false, source: .automatic, customID: nil)?.client == item.client)
        let other = Data(#"{"processIdentifier":8,"title":"Clip","playing":true}"#.utf8)
        #expect(try SystemPlayer.decode(other, event: false, source: .automatic, customID: nil)?.id != item.id)
    }

    @Test func sameTitleOnTheSamePlayerCanStillBeADifferentTrack() throws {
        func sample(_ id: String) throws -> PlayingTrack? {
            let item = metadata.replacingOccurrences(of: "\"Track\"", with: "\"Track\",\"contentItemIdentifier\":\"\(id)\"")
            return try SystemPlayer.decode(Data(item.utf8), event: false, source: .automatic, customID: nil)
        }
        let first = try sample("first")
        let second = try sample("second")
        #expect(second?.change(from: first) == .track)
    }

    @Test func explicitTransportHonorsTheReportedCapabilitiesAndDuration() throws {
        let item = try #require(try SystemPlayer.decode(Data(metadata.utf8), event: false, source: .automatic, customID: nil))
        #expect(try SystemPlayer.arguments(.playPause, track: item, position: 0) == ["send", "1"])
        #expect(try SystemPlayer.arguments(.previous, track: item, position: 0) == ["send", "5"])
        #expect(!item.allows(.next))
        #expect(!item.allows(.repeatOne))
        #expect(try SystemPlayer.arguments(.seekTo, track: item, position: 12.5) == ["seek", "12500000"])
        #expect(throws: SystemPlayer.Failure.self) { try SystemPlayer.arguments(.seekTo, track: item, position: 200) }
        var toggleOnly = item
        toggleOnly.commands = [2]
        #expect(!toggleOnly.allows(.playPause))
    }

    @Test func untitledPlayersUseTheAppName() throws {
        let bare = Data(#"{"processIdentifier":7,"bundleIdentifier":"test.chat","title":"","playing":true}"#.utf8)
        let item = try SystemPlayer.decode(bare, event: false, source: .automatic, customID: nil) { _ in "Chat" }
        #expect(item?.title == "Chat" && item?.untitled == true)
        #expect(try SystemPlayer.decode(bare, event: false, source: .automatic, customID: nil) { _ in nil } == nil)
    }

    @Test func aFollowedAppPrefersItsPlayingSessionAndOffersNoControls() throws {
        let paused = metadata.replacingOccurrences(of: "\"playing\":true", with: "\"playing\":false")
            .replacingOccurrences(of: "\"Track\"", with: "\"Old\"")
        let item = try #require(try SystemPlayer.decodeApp(Data("[\(paused),\(metadata)]".utf8)))
        #expect(item.title == "Track")
        #expect(!item.allows(.playPause) && !item.allows(.next) && !item.allows(.seekTo))
        #expect(try SystemPlayer.decodeApp(Data("[]".utf8)) == nil)
    }

    @Test @MainActor func theLastSongStaysThroughAGapUntilTheNextOne() async throws {
        let image = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )?.representation(using: .png, properties: [:])).base64EncodedString()
        // This process stands in for a browser that is still open.
        func song(_ title: String, cover: Bool, pid: Int32 = getpid()) -> Data {
            let art = cover ? ",\"artworkData\":\"\(image)\"" : ""
            return Data(#"{"type":"data","diff":false,"payload":{"processIdentifier":\#(pid),"title":"\#(title)","playing":true\#(art)}}"#.utf8)
        }
        let empty = Data(#"{"type":"data","diff":false,"payload":{}}"#.utf8)
        let (events, feed) = AsyncThrowingStream<Data, Error>.makeStream()
        let player = PlaybackController(songGap: .milliseconds(300), stream: { _ in events })
        defer { player.select(.off) }
        player.select(.automatic)
        var cleared = 0
        player.onClear = { cleared += 1 }
        var shown = [PlaybackChange]()
        player.onReveal = { shown.append($0) }
        feed.yield(song("One", cover: true))
        try await wait { player.track?.artwork != nil }
        feed.yield(empty)
        try await Task.sleep(for: .milliseconds(120))
        // It looks stopped at once, but the track itself stays as it was.
        #expect(player.track?.title == "One" && player.waiting && player.track?.playing == true)
        player.send(.playPause)
        #expect(!player.sending && player.commandError == nil)
        // The same song can come back unchanged.
        feed.yield(song("One", cover: true))
        try await wait { !player.waiting }
        feed.yield(empty)
        try await wait { player.waiting }
        feed.yield(song("Two", cover: false))
        try await wait { player.track?.title == "Two" }
        #expect(!player.waiting)
        #expect(player.track?.artwork != nil)
        try await Task.sleep(for: .milliseconds(400))
        #expect(cleared == 0 && player.track?.title == "Two")
        try await wait { player.track?.artwork == nil }
        feed.yield(empty)
        try await wait { player.track == nil }
        #expect(cleared == 1 && player.message == "Nothing is playing." && !player.waiting)
        #expect(!shown.contains(.pause) && !shown.contains(.play))
        // No process has this identifier, so nothing can follow and the song goes at once.
        feed.yield(song("Three", cover: false, pid: .max))
        try await wait { player.track?.title == "Three" }
        feed.yield(empty)
        try await wait { player.track == nil }
    }

    @Test @MainActor func anotherAppTakingOverEndsTheChosenSongAtOnce() async throws {
        func song(_ bundle: String) -> Data {
            let payload = #"{"processIdentifier":\#(getpid()),"bundleIdentifier":"\#(bundle)","title":"Song","playing":true}"#
            return Data(#"{"type":"data","diff":false,"payload":\#(payload)}"#.utf8)
        }
        let (events, feed) = AsyncThrowingStream<Data, Error>.makeStream()
        let player = PlaybackController(songGap: .seconds(30), stream: { _ in events })
        defer { player.select(.off) }
        player.select(.custom, customBundleID: "test.chosen")
        feed.yield(song("test.chosen"))
        try await wait { player.track != nil }
        feed.yield(song("test.other"))
        try await wait { player.track == nil }
    }

    @Test @MainActor func aStoppedHelperReconnectsAndKeepsTheTrack() async throws {
        let runs = Runs()
        let event = Data(#"{"type":"data","diff":false,"payload":\#(metadata)}"#.utf8)
        let player = PlaybackController(reconnectDelay: .milliseconds(20), stream: { _ in
            let run = runs.next()
            return AsyncThrowingStream { output in
                if run != 2 { output.yield(event) }
                if run < 3 { output.finish(throwing: SystemPlayer.Failure.unavailable) }
            }
        })
        defer { player.select(.off) }
        var cleared = 0
        player.select(.automatic)
        player.onClear = { cleared += 1 }
        try await wait { runs.count == 3 && player.track != nil }
        #expect(cleared == 1 && player.message == "Playing")
    }

    @Test @MainActor func followingShowsTheChosenAppWhileAnotherIsActive() async throws {
        // Finder is always running, so it can stand in for the chosen app.
        let chosen = "com.apple.finder"
        let other = Data(#"{"type":"data","diff":false,"payload":\#(metadata)}"#.utf8)
        let own = Data("[\(metadata.replacingOccurrences(of: "test.player", with: chosen))]".utf8)
        let player = PlaybackController(stream: { arguments in
            AsyncThrowingStream { output in
                output.yield(arguments == PlayerAdapter.updates ? other : own)
                if arguments != PlayerAdapter.updates { output.finish() }
            }
        })
        defer { player.select(.off) }
        player.select(.custom, customBundleID: chosen)
        try await wait { player.message.hasPrefix("Waiting for this app") }
        #expect(player.track == nil)
        player.select(.custom, customBundleID: chosen, followsApp: true)
        try await wait { player.track != nil }
        #expect(player.track?.client?.parent == chosen && player.track?.allows(.playPause) == false)
    }

    @Test func aFollowedTrackChangeArrivesWithItsCover() async throws {
        let image = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )?.representation(using: .png, properties: [:])).base64EncodedString()
        let runs = Runs()
        func read(_ title: String, current: PlayingTrack?) async throws -> PlayingTrack? {
            let plain = metadata.replacingOccurrences(of: "\"Track\"", with: "\"\(title)\"")
            return try await SystemPlayer.readApp("test.player", current: current) { arguments in
                _ = runs.next()
                let cover = arguments.contains("--no-artwork") ? "" : ",\"artworkData\":\"\(image)\""
                return AsyncThrowingStream { output in
                    output.yield(Data("[\(plain.dropLast())\(cover)}]".utf8))
                    output.finish()
                }
            }
        }
        let first = try await read("One", current: nil)
        #expect(first?.artwork != nil && runs.count == 1)
        #expect(try await read("One", current: first)?.artwork == nil && runs.count == 2)
        #expect(try await read("Two", current: first)?.artwork != nil && runs.count == 4)
    }

    @MainActor private func wait(until done: () -> Bool) async throws {
        for _ in 0 ..< 200 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(done())
    }

    @Test func missingOrUnusableDataDoesNotCreateATrack() throws {
        for string in ["null", "{}", #"{"title":"Something","playing":true}"#] {
            #expect(try SystemPlayer.decode(Data(string.utf8), event: false, source: .automatic, customID: nil) == nil)
        }
        let diff = Data(#"{"type":"data","diff":true,"payload":{}}"#.utf8)
        #expect(throws: SystemPlayer.Failure.self) {
            try SystemPlayer.decode(diff, event: true, source: .automatic, customID: nil)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENMEDIA_TEST_APP"] != nil))
    func packagedAdapterReturnsDecodableDataEvenWhenIdle() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["OPENMEDIA_TEST_APP"])
        let bundle = try #require(Bundle(path: path))
        for arguments in [PlayerAdapter.snapshot, PlayerAdapter.updates] {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    for try await data in try PlayerAdapter.run(arguments, bundle: bundle) {
                        _ = try SystemPlayer.decode(data, event: arguments == PlayerAdapter.updates, source: .automatic, customID: nil)
                        return
                    }
                    throw SystemPlayer.Failure.invalidResponse
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(8))
                    throw SystemPlayer.Failure.unavailable
                }
                defer { group.cancelAll() }
                try await group.next()
            }
        }
    }

    @Test func progressUsesTheReportedPlaybackRate() throws {
        let now = Date()
        let time = try #require(TrackTime(elapsed: 10, duration: 60, sampled: now, rate: 1.5))
        #expect(time.position(at: now.addingTimeInterval(4), playing: true) == 16)
        #expect(time.position(at: now.addingTimeInterval(4), playing: false) == 10)
    }
}
