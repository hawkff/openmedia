import AppKit
@testable import OpenMedia
import OpenMediaCore
import Testing

@Suite(.serialized) @MainActor
struct StatusMenuTests {
    @Test func nativeActionsStayReachableWithoutAnOutputOrPlayer() async throws {
        _ = NSApplication.shared
        var pages = [SettingsPage?]()
        var quits = 0
        let status = StatusMenuController(
            audio: AudioController(backend: StubBackend()) { _, _ in }, playback: PlaybackController(),
            inputWarning: { "Check Key Handling…" }, settings: { pages.append($0) }, quit: { quits += 1 }
        )
        #expect(status.install())
        defer { status.stop() }
        let item = try #require(status.statusItem)
        #expect(status.install())
        #expect(status.statusItem === item)
        let image = try #require(item.button?.image)
        #expect(image.isTemplate)
        #expect(image.size == NSSize(width: 18, height: 16))
        #expect(image.tiffRepresentation != nil)
        #expect(item.menu === status.menu)
        status.menuNeedsUpdate(status.menu)
        let titles = status.menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        #expect(titles == ["Check Key Handling…", "Settings…", "Check for Updates…", "Quit OpenMedia"])
        for command in [StatusMenuCommand.input, .settings, .quit] {
            let entry = try #require(status.menu.item(withTag: command.rawValue))
            #expect(entry.isEnabled)
            status.menu.performActionForItem(at: status.menu.index(of: entry))
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(pages == [.input, nil])
        #expect(quits == 1)
        let commands = try #require(NSApplication.shared.mainMenu?.items.first?.submenu)
        #expect(commands.items.first?.keyEquivalent == ",")
        #expect(commands.items.last?.keyEquivalent == "q")
        status.stop()
        #expect(status.statusItem == nil)
    }

    @Test func activeTrackAddsOnlyTransportToTheMenu() async throws {
        _ = NSApplication.shared
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let player = PlaybackController(resolve: { _ in 12 }, perform: { _, _, _, _, _, _ in .preview })
        player.select(.music)
        defer { player.select(.off) }
        for _ in 0 ..< 100 where player.track == nil { try await Task.sleep(for: .milliseconds(10)) }
        let track = try #require(player.track)
        let status = StatusMenuController(
            audio: AudioController(backend: StubBackend()) { _, _ in }, playback: player,
            inputWarning: { nil }, settings: { _ in }, quit: {}
        )
        // The controller holds its preferences weakly.
        let settings = AppSettings(defaults: defaults)
        #expect(status.install(preferences: settings))
        defer { status.stop() }
        let transport = track.playing ? "Pause" : "Play"
        func titles() -> [String] {
            status.menuNeedsUpdate(status.menu)
            return status.menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        }
        withExtendedLifetime(settings) {
            #expect(titles() == [transport, "Settings…", "Check for Updates…", "Quit OpenMedia"])
            defaults.set("Retired player", forKey: "playerSource")
            #expect(titles() == [transport, "Choose Playback App…", "Settings…", "Check for Updates…", "Quit OpenMedia"])
        }
    }

    @Test func menuUsesCachedReadingsAndNeverRetargetsMute() throws {
        _ = NSApplication.shared
        let backend = StubBackend()
        let audio = AudioController(backend: backend) { _, _ in }
        audio.start()
        defer { audio.stop() }
        let status = StatusMenuController(
            audio: audio, playback: PlaybackController(), inputWarning: { nil }, settings: { _ in }, quit: {}
        )
        let menu = status.menu
        status.menuNeedsUpdate(menu)
        #expect(backend.reads == 1 && backend.expectedDevices.isEmpty)
        let mute = try #require(menu.item(withTag: StatusMenuCommand.mute.rawValue))
        #expect(mute.title == "Mute")
        menu.performActionForItem(at: menu.index(of: mute))
        #expect(audio.snapshot?.isMuted == true)
        status.menuNeedsUpdate(menu)
        let unmute = try #require(menu.item(withTag: StatusMenuCommand.mute.rawValue))
        #expect(unmute.title == "Unmute")
        backend.snapshot = AudioSnapshot(
            deviceID: 8, deviceName: "Other", channels: [], canSetVolume: false, isMuted: true, canSetMute: true
        )
        backend.onChange?()
        menu.performActionForItem(at: menu.index(of: unmute))
        #expect(backend.expectedDevices == [7])
        backend.snapshot = .preview
        backend.onChange?()
        status.menuNeedsUpdate(menu)
        #expect(menu.item(withTag: StatusMenuCommand.mute.rawValue) == nil)
        backend.readFailure = AudioFailure.noOutput
        backend.onChange?()
        status.menuNeedsUpdate(menu)
        #expect(menu.item(withTag: StatusMenuCommand.sound.rawValue) != nil)
        #expect(menu.item(withTag: StatusMenuCommand.mute.rawValue) == nil)
    }
}
