import AppKit
@testable import OpenMedia
import Testing

@MainActor
struct FullScreenTests {
    @Test func onlyDisplaysOnAFullScreenSpaceCount() {
        let desktop: [String: Any] = ["Display Identifier": "desk", "Current Space": ["type": 0, "id64": 3]]
        let movie: [String: Any] = ["Display Identifier": "movie", "Current Space": ["type": 4, "pid": 12]]
        let unnamed: [String: Any] = ["Current Space": ["type": 4]]
        let odd: [String: Any] = ["Display Identifier": "odd", "Current Space": "4"]
        let managed = [desktop, movie, unnamed, odd, ["Display Identifier": "idle"]]
        #expect(FullScreenDetector.fullScreenDisplays(managed) == ["movie"])
        #expect(FullScreenDetector.fullScreenDisplays([]).isEmpty)
    }

    @Test func fullScreenAppliesToTheDisplayThatShowsIt() {
        func full(
            _ display: String?, among displays: Set<String> = [], _ options: NSApplication.PresentationOptions = [],
            active: Bool = true
        ) -> Bool {
            FullScreenDetector.isFullScreen(display, among: displays, options: options, active: active)
        }
        // A zoomed window leaves the desktop Space and the presentation alone.
        #expect(!full(nil))
        #expect(!full("desk", [.autoHideDock]))
        #expect(full("movie", among: ["movie"], active: false))
        #expect(!full("desk", among: ["movie"]))
        #expect(!full(nil, among: ["movie"]))
        #expect(full("desk", among: ["Main"], active: false))
        for options in [NSApplication.PresentationOptions.hideMenuBar, .autoHideMenuBar, .fullScreen] {
            #expect(full("desk", [options, .hideDock]))
            #expect(!full("desk", [options, .hideDock], active: false))
        }
    }

    @Test func independentChoicesPersistAndManualActionsAreAlwaysAvailable() throws {
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        for origin in [PlaybackPresentation.widgets, .banner, .hover] {
            #expect(settings.fullScreenPlayback.hides(origin))
        }
        #expect(!settings.fullScreenPlayback.hides(.manual))
        #expect(!settings.fullScreenPlayback.hides(.preview))
        settings.fullScreenPlayback.hover = false
        settings.fullScreenPlayback.setEnabled(false)
        #expect(!settings.fullScreenPlayback.hides(.widgets))
        settings.fullScreenPlayback.setEnabled(true)
        let saved = AppSettings(defaults: defaults).fullScreenPlayback
        #expect(saved.hides(.banner) && saved.hides(.widgets) && !saved.hides(.hover))
    }

    @Test func enteringFullScreenClosesAutomaticCardsAndRestoresWidgetsAfterExit() async throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.main)
        let top = screen.frame.maxY - 32
        let width = screen.frame.width / 2 - 90
        let camera = try #require(CameraHousing(
            left: CGRect(x: screen.frame.minX, y: top, width: width, height: 32),
            right: CGRect(x: screen.frame.midX + 90, y: top, width: width, height: 32)
        ))
        let hud = HUDPresenter(cameraHousing: { _ in camera })
        hud.isFullScreen = { _ in false }
        hud.style = .notch
        let hover = NotchHover()
        hud.willCoverCamera = { hover.hideStrip() }
        let player = PlaybackController(resolve: { _ in 12 }, perform: { _, _, _, _, _, _ in .preview })
        player.select(.music)
        defer { hover.stop(); player.select(.off); hud.stop() }
        for _ in 0 ..< 100 where player.track == nil { try await Task.sleep(for: .milliseconds(10)) }
        hover.update(player: player, policy: .active, dock: true, expand: false, hud: hud)
        #expect(hover.panel?.isVisible == true)
        hud.showMedia(player, origin: .banner)
        #expect(hud.isVisible && hud.cameraCap?.isVisible == true)
        hud.isFullScreen = { _ in true }
        try await Task.sleep(for: .milliseconds(600))
        #expect(!hud.isVisible && hud.cameraCap?.isVisible == false && hover.panel == nil)
        hud.showMedia(player, origin: .hover)
        #expect(!hud.isVisible)
        hud.showMedia(player, origin: .banner)
        #expect(!hud.isVisible)
        hud.showMedia(player, origin: .manual)
        #expect(hud.isVisible)
        hud.stop()
        hud.isFullScreen = { _ in false }
        try await Task.sleep(for: .milliseconds(300))
        #expect(hover.panel?.isVisible == true)
    }
}
