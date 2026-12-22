import AppKit
import PlayerBridge

struct SystemClient: Equatable, Sendable {
    let pid: pid_t
    /// Command-line players such as mpv publish a session without a bundle identifier.
    let bundle: String?
    let parent: String?

    func matches(_ id: String) -> Bool {
        bundle == id || parent == id
    }
}

enum SystemPlayer {
    enum Failure: Error {
        case unavailable, invalidResponse, changed, unsupported
    }

    private struct Event: Decodable {
        let type: String
        let diff: Bool
        let payload: Metadata
    }

    private struct Command: Decodable {
        let id: Int?
        let enabled: Bool?
    }

    private struct Metadata: Decodable {
        let processIdentifier: pid_t?
        let bundleIdentifier: String?
        let parentApplicationBundleIdentifier: String?
        let title: String?
        let contentItemIdentifier: String?
        let artist: String?
        let album: String?
        let playing: Bool?
        let durationMicros: Double?
        let elapsedTimeMicros: Double?
        let timestampEpochMicros: Double?
        let artworkData: Data?
        let playbackRate: Double?
        let supportedCommands: [Command]?
    }

    static func decode(
        _ data: Data, event: Bool, source: PlayerSource, customID: String?, appName: (SystemClient) -> String? = appName
    ) throws -> PlayingTrack? {
        guard data.count <= PlayerAdapter.limit else { throw Failure.invalidResponse }
        let item: Metadata
        if event {
            let update = try JSONDecoder().decode(Event.self, from: data)
            guard update.type == "data", !update.diff else { throw Failure.invalidResponse }
            item = update.payload
        } else {
            guard let live = try JSONDecoder().decode(Metadata?.self, from: data) else { return nil }
            item = live
        }
        return try track(item, appName: appName) { source.accepts($0, customID: customID) }
    }

    /// Decodes away from the main actor, because covers can be large.
    static func decodeUpdate(_ data: Data, source: PlayerSource, customID: String?) async throws -> PlayingTrack? {
        try decode(data, event: true, source: source, customID: customID)
    }

    /// Reads one app's players. macOS sends commands only to the active player, so this track offers none.
    static func decodeApp(_ data: Data, appName: (SystemClient) -> String? = appName) throws -> PlayingTrack? {
        guard data.count <= PlayerAdapter.limit else { throw Failure.invalidResponse }
        let tracks = try JSONDecoder().decode([Metadata].self, from: data).compactMap { try track($0, appName: appName) { _ in true } }
        var item = tracks.first(where: \.playing) ?? tracks.first
        item?.commands = []
        return item
    }

    /// Skips a cover that is already on screen, and reads it when the track changes.
    static func readApp(_ id: String, current: PlayingTrack?, stream: PlaybackController.Stream) async throws -> PlayingTrack? {
        func read(_ options: [String]) async throws -> PlayingTrack? {
            var next: PlayingTrack?
            for try await data in try stream(PlayerAdapter.app(id) + options) { next = try decodeApp(data) }
            return next
        }
        guard current?.artwork != nil else { return try await read([]) }
        let next = try await read(["--no-artwork"])
        return next?.change(from: current) == .track ? try await read([]) : next
    }

    private static func track(
        _ item: Metadata, appName: (SystemClient) -> String?, accepts: (SystemClient) -> Bool
    ) throws -> PlayingTrack? {
        guard let pid = item.processIdentifier, pid > 0, let playing = item.playing else { return nil }
        let bundle = item.bundleIdentifier.flatMap { $0.isEmpty ? nil : $0 }
        let parent = item.parentApplicationBundleIdentifier.flatMap { $0.isEmpty ? nil : $0 }
        let client = SystemClient(pid: pid, bundle: bundle, parent: parent)
        let given = item.title.flatMap { $0.isEmpty ? nil : $0 }
        guard accepts(client), let title = given ?? appName(client) else { return nil }

        let artist = item.artist ?? ""
        let album = item.album ?? ""
        guard [title, artist, album, bundle ?? "", client.parent ?? ""].allSatisfy({ $0.utf8.count <= 4096 }) else {
            throw Failure.invalidResponse
        }
        let fields = [bundle ?? "", client.parent ?? "", String(pid), item.contentItemIdentifier ?? "", title, artist, album]
        let identity = fields.map { "\($0.utf8.count):\($0)" }.joined()
        let timestamp = item.timestampEpochMicros.map { Date(timeIntervalSince1970: $0 / 1e6) } ?? .now
        let time = TrackTime(
            elapsed: item.elapsedTimeMicros.map { $0 / 1e6 }, duration: item.durationMicros.map { $0 / 1e6 },
            sampled: min(timestamp, .now), rate: item.playbackRate ?? 1
        )
        let artwork = item.artworkData.flatMap { $0.count <= 8 * 1024 * 1024 ? SpotifyArtwork.thumbnail($0) : nil }
        let commands = item.supportedCommands.map { Set($0.compactMap { $0.enabled == true ? $0.id : nil }) }
        return PlayingTrack(
            id: identity, title: title, artist: artist, album: album, playing: playing,
            artwork: artwork, time: time, client: client, commands: commands, untitled: given == nil
        )
    }

    static func arguments(_ action: OMPlayerAction, track: PlayingTrack, position: Double) throws -> [String] {
        let code: Int
        switch action {
        case .playPause:
            code = track.playing ? 1 : 0
        case .next: code = 4
        case .previous: code = 5
        case .seekTo:
            guard track.commands?.isEmpty != true, let time = track.time,
                  position.isFinite, (0 ... time.duration).contains(position) else { throw Failure.unsupported }
            return ["seek", String(Int64(position * 1e6))]
        default: throw Failure.unsupported
        }
        guard track.commands?.contains(code) == true else { throw Failure.unsupported }
        return ["send", String(code)]
    }

    static func send(_ action: OMPlayerAction, expected: PlayingTrack, position: Double) async throws {
        var current: PlayingTrack?
        for try await data in try PlayerAdapter.run(PlayerAdapter.snapshot) {
            current = try decode(data, event: false, source: .automatic, customID: nil)
        }
        try Task.checkCancellation()
        guard let current, current.client == expected.client, current.change(from: expected) == nil,
              let client = current.client, isRunning(client) else { throw Failure.changed }
        let parameters = try arguments(action, track: current, position: position)
        for try await _ in try PlayerAdapter.run(parameters) {}
    }
}

extension SystemPlayer {
    static func appName(_ client: SystemClient) -> String? {
        let parent = client.parent.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
        return (parent ?? NSRunningApplication(processIdentifier: client.pid))?.localizedName
    }

    /// EPERM means the process exists under another user.
    static func exists(_ client: SystemClient) -> Bool { kill(client.pid, 0) == 0 || errno == EPERM }

    /// A player without a bundle identifier may not be a registered app, so only its process can be checked.
    private static func isRunning(_ client: SystemClient) -> Bool {
        guard let bundle = client.bundle else { return exists(client) }
        return NSRunningApplication(processIdentifier: client.pid)?.bundleIdentifier == bundle
    }
}

enum PlayerAdapter {
    static let limit = 12 * 1024 * 1024
    static let snapshot = ["get", "--micros", "--no-artwork", "--allow-missing-title"]
    static let updates = ["stream", "--no-diff", "--micros", "--debounce=80", "--allow-missing-title"]

    static func app(_ id: String) -> [String] { ["get", "--micros", "--allow-missing-title", "--bundle-id=\(id)"] }

    static func run(_ arguments: [String], bundle: Bundle = .main) throws -> AsyncThrowingStream<Data, Error> {
        try Task.checkCancellation()
        guard let base = bundle.resourceURL, let frameworks = bundle.privateFrameworksURL else {
            throw SystemPlayer.Failure.unavailable
        }
        let script = base.appendingPathComponent("SystemPlayer/mediaremote-adapter.pl")
        let framework = frameworks.appendingPathComponent("MediaRemoteAdapter.framework")
        guard FileManager.default.isReadableFile(atPath: script.path),
              FileManager.default.isReadableFile(atPath: framework.path) else { throw SystemPlayer.Failure.unavailable }
        let task = Process()
        let pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        task.arguments = [script.path, framework.path] + arguments
        task.environment = ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        try task.run()
        let streaming = arguments.first == "stream"
        return AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { output in
            output.onTermination = { _ in
                if task.isRunning { task.terminate() }
            }
            if !streaming {
                DispatchQueue.global().asyncAfter(deadline: .now() + 4) {
                    if task.isRunning { output.finish(throwing: SystemPlayer.Failure.unavailable) }
                }
            }
            DispatchQueue.global(qos: .utility).async {
                read(pipe.fileHandleForReading, task: task, streaming: streaming, output: output)
            }
        }
    }

    private static func read(_ reader: FileHandle, task: Process, streaming: Bool, output: AsyncThrowingStream<Data, Error>.Continuation) {
        defer { try? reader.close() }
        var line = Data()
        do {
            var buffer = [UInt8](repeating: 0, count: 65536)
            while true {
                // A short metadata line must not wait for a full buffer or the end of the stream.
                let count = buffer.withUnsafeMutableBytes { Darwin.read(reader.fileDescriptor, $0.baseAddress, $0.count) }
                if count < 0, errno == EINTR { continue }
                if count < 0 { throw SystemPlayer.Failure.unavailable }
                if count == 0 { break }
                let chunk = buffer.prefix(count)
                for part in chunk.split(separator: 10, omittingEmptySubsequences: false) {
                    guard line.count + part.count <= limit else { throw SystemPlayer.Failure.invalidResponse }
                    line.append(contentsOf: part)
                    if part.endIndex < chunk.endIndex, !line.isEmpty {
                        output.yield(line)
                        line = Data()
                    }
                }
            }
            if !line.isEmpty { output.yield(line) }
            task.waitUntilExit()
            guard task.terminationStatus == 0, !streaming else { throw SystemPlayer.Failure.unavailable }
            output.finish()
        } catch {
            output.finish(throwing: error)
        }
    }
}
