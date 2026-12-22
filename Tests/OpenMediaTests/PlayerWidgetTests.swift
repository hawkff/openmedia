import AppKit
@testable import OpenMedia
import OpenMediaCore
import SwiftUI
import Testing

@MainActor
struct PlayerWidgetTests {
    @Test func clickableArtworkTracksTheSelectedSideAndNeverCoversTheCamera() throws {
        let camera = try #require(CameraHousing(
            left: CGRect(x: 0, y: 924, width: 645.5, height: 32),
            right: CGRect(x: 824.5, y: 924, width: 645.5, height: 32)
        ))
        for leading in NotchWidget.allCases {
            for trailing in NotchWidget.allCases {
                let style = PlayerStyle(leading: leading, trailing: trailing)
                let hits = style.slots(around: camera).filter(\.widget.isCover).map(\.frame)
                #expect(hits.count == [leading, trailing].filter(\.isCover).count)
                for hit in hits {
                    #expect(!hit.intersects(camera.rect))
                    #expect(style.frame(around: camera).contains(hit))
                    #expect(hit.width == 38 && hit.height == 32)
                    #expect(hit.maxY == camera.rect.maxY)
                }
            }
        }
    }

    @Test func artworkButtonTracksVisibilityAndDispatchesToTheDisplayedPlayer() async throws {
        let screen = try #require(NSScreen.main)
        let top = screen.frame.maxY - 32
        let width = screen.frame.width / 2 - 89.5
        let camera = try #require(CameraHousing(
            left: CGRect(x: screen.frame.minX, y: top, width: width, height: 32),
            right: CGRect(x: screen.frame.midX + 89.5, y: top, width: width, height: 32)
        ))
        let hud = HUDPresenter(cameraHousing: { _ in camera })
        let hover = NotchHover()
        let player = PlaybackController(resolve: { _ in 12 }, perform: { _, _, _, _, _, _ in .preview })
        player.select(.music)
        defer { hover.stop(); player.select(.off); hud.stop() }
        for _ in 0 ..< 100 where player.track == nil { try await Task.sleep(for: .milliseconds(10)) }
        hover.update(player: player, policy: .active, dock: true, expand: false, hud: hud)
        for _ in 0 ..< 100 where hover.panel == nil { try await Task.sleep(for: .milliseconds(10)) }
        let strip = try #require(hover.panel)
        let child = try #require(strip.childWindows?.first)
        try await Task.sleep(for: .milliseconds(260))
        #expect(hover.panel === strip)
        #expect(strip.ignoresMouseEvents && !child.ignoresMouseEvents && child.isVisible)
        #expect(child.frame.maxX <= camera.rect.minX + 0.5)
        #expect(child.frame.maxY == camera.rect.maxY)
        // A new song updates the strip in place and gives it fresh buttons.
        hover.update(player: player, policy: .active, dock: true, expand: false, hud: hud)
        #expect(hover.panel === strip && strip.isVisible && !child.isVisible)
        #expect(strip.childWindows?.count == 2)
        let fresh = try #require(strip.childWindows?.first)
        let button = try #require(fresh.contentView as? NSButton)
        let action = try #require(button.action)
        #expect(NSApp.sendAction(action, to: button.target, from: button))
        #expect(player.sending)
        hover.stop()
        #expect(!fresh.isVisible && !strip.isVisible)
    }

    @Test func coverActionsDoNotHideUnrelatedTrackChanges() {
        var before = PlayingTrack.preview
        before.client = SystemClient(pid: 88, bundle: "test.music", parent: nil)
        var pause = PlayingTrack(id: "new", title: before.title, artist: before.artist, album: before.album, playing: false)
        pause.client = before.client
        pause.time = before.time
        #expect(pause.confirmsCoverPress(on: before))
        let metadata = PlayingTrack(
            id: "intermediate", title: before.title, artist: before.artist, album: before.album,
            playing: true, time: before.time, client: before.client
        )
        #expect(metadata.confirmsCoverPress(on: before))
        let replacement = PlayingTrack(id: "2", title: "Next", artist: "", album: "", playing: false, client: before.client)
        #expect(!replacement.confirmsCoverPress(on: before))
        #expect(!before.confirmsCoverPress(on: before))
    }

    @Test func theStripStaysThroughAGapWithoutACoverButton() async throws {
        let screen = try #require(NSScreen.main)
        let (top, width) = (screen.frame.maxY - 32, screen.frame.width / 2 - 89.5)
        let camera = try #require(CameraHousing(
            left: CGRect(x: screen.frame.minX, y: top, width: width, height: 32),
            right: CGRect(x: screen.frame.midX + 89.5, y: top, width: width, height: 32)
        ))
        func song(_ title: String) -> Data {
            let commands = #"[{"id":0,"enabled":true},{"id":1,"enabled":true}]"#
            let payload = #"{"processIdentifier":\#(getpid()),"title":"\#(title)","playing":true,"supportedCommands":\#(commands)}"#
            return Data(#"{"type":"data","diff":false,"payload":\#(payload)}"#.utf8)
        }
        let (events, feed) = AsyncThrowingStream<Data, Error>.makeStream()
        let player = PlaybackController(songGap: .seconds(30), stream: { _ in events })
        let hud = HUDPresenter(cameraHousing: { _ in camera })
        hud.playerStyle.hidePaused = true
        let hover = NotchHover()
        defer { hover.stop(); player.select(.off); hud.stop() }
        func settle(_ done: () -> Bool) async throws {
            for _ in 0 ..< 200 where !done() { try await Task.sleep(for: .milliseconds(10)) }
            try #require(done())
        }
        player.select(.automatic)
        feed.yield(song("One"))
        try await settle { player.track != nil }
        hover.update(player: player, policy: .active, dock: true, expand: false, hud: hud)
        let strip = try #require(hover.panel)
        #expect(strip.childWindows?.count == 2)
        feed.yield(Data(#"{"type":"data","diff":false,"payload":{}}"#.utf8))
        try await settle { strip.childWindows?.count == 1 }
        #expect(hover.panel === strip && strip.isVisible)
        feed.yield(song("Two"))
        try await settle { strip.childWindows?.count == 2 }
        #expect(hover.panel === strip && strip.isVisible)
    }

    @Test func notchPreviewKeepsItsHeightBetweenSongs() {
        let player = PlaybackController()
        func height(sample: Bool) -> CGFloat {
            NSHostingView(rootView: NotchPreview(player: player, sample: sample, style: PlayerStyle(), motion: .system)).fittingSize.height
        }
        #expect(player.track == nil && height(sample: true) > 50)
        #expect(height(sample: false) == height(sample: true))
    }

    @Test func speakerShowsOnlyTheWavesForTheCurrentLevel() {
        #expect(AudioSnapshot.volumeSymbol(0) == "speaker.slash.fill")
        #expect(AudioSnapshot.volumeSymbol(0.31) == "speaker.wave.1.fill")
        #expect(AudioSnapshot.volumeSymbol(0.5) == "speaker.wave.2.fill")
        #expect(AudioSnapshot.volumeSymbol(1) == "speaker.wave.3.fill")
    }

    @Test func customPlayerAndAlertSettingsPersistWithoutOptingInOnLaunch() throws {
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.playerSource == .off)
        #expect(!settings.alertPreferences.headphones && !settings.alertPreferences.battery)
        settings.playerSource = .custom
        settings.customPlayerID = "test.player"
        settings.playerStyle.leading = .bars
        settings.playerStyle.trailing = .vinyl
        settings.alertPreferences.lowBattery = true
        let restored = AppSettings(defaults: defaults)
        #expect(restored.customPlayerID == "test.player" && restored.playerSource == .custom)
        #expect(restored.playerStyle.leading == .bars && restored.playerStyle.trailing == .vinyl)
        restored.resetAppearanceAndPlayer()
        #expect(restored.playerStyle == PlayerStyle() && restored.customPlayerID == nil)
        #expect(restored.alertPreferences.lowBattery)
    }
}
