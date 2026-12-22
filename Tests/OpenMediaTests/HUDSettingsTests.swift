import AppKit
@testable import OpenMedia
import OpenMediaCore
import SwiftUI
import Testing

@Suite(.serialized) @MainActor
struct HUDSettingsTests {
    @Test func hoverRequiresDwellAndNeverReopensUntilThePointerLeaves() throws {
        let hover = NotchHover()
        let screen = try #require(NSScreen.main)
        let now = ContinuousClock.now
        #expect(!hover.shouldReveal(over: screen, blocked: false, now: now))
        #expect(!hover.shouldReveal(over: screen, blocked: false, now: now + .milliseconds(100)))
        #expect(!hover.shouldReveal(over: screen, blocked: true, now: now + .seconds(1)))
        #expect(!hover.shouldReveal(over: screen, blocked: false, now: now + .seconds(2)))
        #expect(hover.shouldReveal(over: screen, blocked: false, now: now + .seconds(3)))
        #expect(!hover.shouldReveal(over: screen, blocked: false, now: now + .seconds(4)))
        #expect(!hover.shouldReveal(over: nil, blocked: false))
        #expect(!hover.shouldReveal(over: screen, blocked: false, now: now))
        hover.stop()
        #expect(!hover.shouldReveal(over: screen, blocked: false, now: now + .seconds(1)))
    }

    @Test func restingPointerOpensThePlayerOnlyAfterLeavingAndReturning() throws {
        let hover = NotchHover()
        let screen = try #require(NSScreen.main)
        let now = ContinuousClock.now
        for second in 0 ... 2 {
            #expect(!hover.shouldReveal(over: screen, blocked: false, moved: false, now: now + .seconds(second)))
        }
        #expect(!hover.shouldReveal(over: screen, blocked: false, moved: true, now: now + .seconds(3)))
        #expect(!hover.shouldReveal(over: nil, blocked: false, moved: true, now: now + .seconds(4)))
        #expect(!hover.shouldReveal(over: screen, blocked: false, moved: true, now: now + .seconds(5)))
        #expect(hover.shouldReveal(over: screen, blocked: false, moved: false, now: now + .seconds(6)))
    }

    @Test func notchUsesOnlyTheGapBetweenMenuBarAreas() throws {
        let left = CGRect(x: -1600, y: 920, width: 720, height: 32)
        let right = CGRect(x: -720, y: 920, width: 720, height: 32)
        let region = try #require(NotchHover.region(left: left, right: right))
        #expect(region.contains(CGPoint(x: -800, y: 940)))
        #expect(!region.contains(CGPoint(x: -900, y: 940)))
        #expect(!region.contains(CGPoint(x: -800, y: 905)))
        #expect(NotchHover.region(left: nil, right: right) == nil)
        #expect(NotchHover.region(left: right, right: left) == nil)
    }

    @Test func levelAndMediaWindowsAttachToTheHousingRatherThanTheVisibleFrame() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.main)
        let frame = screen.frame
        let y = frame.maxY - 32
        let housing = try #require(CameraHousing(
            left: CGRect(x: frame.minX, y: y, width: frame.width / 2 - 100, height: 32),
            right: CGRect(x: frame.midX + 80, y: y, width: frame.width / 2 - 80, height: 32)
        ))
        let hud = HUDPresenter(cameraHousing: { _ in housing })
        defer { hud.stop() }
        hud.style = .notch
        hud.show(.preview, feedback: .preview)
        let panel = try #require(hud.panel)
        #expect(panel.level.rawValue > NSWindow.Level.statusBar.rawValue)
        #expect(panel.ignoresMouseEvents)
        #expect(abs(panel.frame.maxY - frame.maxY) <= 1)
        #expect(abs(panel.frame.midX - housing.rect.midX) <= 1)
        #expect(abs(panel.frame.width - housing.rect.width - 2 * HousingBackground.lip) <= 1)
        #expect(panel.frame.height > housing.rect.height)
        hud.showMedia(PlaybackController(), origin: .preview, on: screen)
        #expect(!panel.ignoresMouseEvents)
        #expect(abs(panel.frame.maxY - housing.rect.minY) <= 1)
        #expect(panel.frame.minY < housing.rect.minY)
        let cap = try #require(hud.cameraCap)
        #expect(cap.isVisible && cap.ignoresMouseEvents)
        #expect(abs(cap.frame.maxY - housing.rect.maxY) <= 1)
        #expect(abs(cap.frame.minY - panel.frame.maxY) <= 1)
        #expect(abs(cap.frame.midX - panel.frame.midX) <= 1)
        let compactHeight = panel.frame.height
        hud.showMedia(PlaybackController(), origin: .preview, on: screen, expanded: true)
        #expect(panel.frame.height > compactHeight)
        #expect(abs(panel.frame.maxY - housing.rect.minY) <= 1)
        hud.style = .classic
        hud.show(.preview, feedback: .preview)
        #expect(!cap.isVisible)
        #expect(panel.level == .floating)
        #expect(panel.frame.maxY <= screen.visibleFrame.maxY)
    }

    @Test func sideNotchUsesOnlyTheCameraBandAndDoesNotMoveOnRepeats() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.main)
        let frame = screen.frame
        let width = frame.width / 2 - 89.5
        let housing = try #require(CameraHousing(
            left: CGRect(x: frame.minX, y: frame.maxY - 32, width: width, height: 32),
            right: CGRect(x: frame.maxX - width, y: frame.maxY - 32, width: width, height: 32)
        ))
        let hud = HUDPresenter(cameraHousing: { _ in housing })
        defer { hud.stop() }
        hud.style = .notch
        hud.notchLayout = .sides
        hud.motion = .animate
        hud.notchThickness = 10
        hud.show(.preview, feedback: .preview)
        let panel = try #require(hud.panel)
        let host = try #require(panel.contentView as? NSHostingView<LevelPopup>)
        let band = panel.frame
        #expect(panel.ignoresMouseEvents && panel.attachesToHousing)
        #expect(abs(band.midX - housing.rect.midX) <= 1)
        #expect(band.height == housing.rect.height && band.maxY == housing.rect.maxY)
        #expect(band.width == housing.rect.width + 2 * (CameraHousing.sideWidth + HousingBackground.lip))
        #expect(host.rootView.meter.notchThickness == 10)
        hud.showKeyboard(0.7, isPreview: true)
        let wide = panel.frame
        #expect(wide.width > band.width && wide.height == band.height)
        #expect(abs(wide.midX - band.midX) <= 1)
        hud.showBrightness(.preview, isPreview: true)
        #expect(panel.frame == wide)
        hud.showExternal(ExternalAdjustment(displayID: nil, level: .mute(true)))
        #expect(panel.frame == band)
        hud.show(.preview, feedback: .upperLimit)
        #expect(panel.contentView === host && panel.frame == band)
        #expect(host.rootView.stretchMargin == .zero)
        hud.showMedia(PlaybackController(), origin: .preview, on: screen)
        #expect(!panel.ignoresMouseEvents && abs(panel.frame.maxY - housing.rect.minY) <= 1)
    }

    @Test func sideNotchFallsBackWhenEitherSideOrTheHousingIsMissing() throws {
        _ = NSApplication.shared
        let narrow = try #require(CameraHousing(
            left: CGRect(x: 0, y: 0, width: 70, height: 32), right: CGRect(x: 250, y: 0, width: 300, height: 32)
        ))
        #expect(narrow.availableSideWidth < CameraHousing.sideWidth)
        let hud = HUDPresenter(cameraHousing: { _ in nil })
        defer { hud.stop() }
        hud.style = .notch
        hud.notchLayout = .sides
        hud.show(.preview, feedback: .change)
        let panel = try #require(hud.panel)
        #expect(panel.frame.size == NSSize(width: 200, height: 30))
        #expect(panel.ignoresMouseEvents && !panel.attachesToHousing)
    }
}

extension HUDSettingsTests {
    @Test func levelGeometryDoesNotFollowTheReadingOrDeviceName() throws {
        _ = NSApplication.shared
        let hud = HUDPresenter()
        defer { hud.stop() }
        for (style, width, height) in [(HUDStyle.classic, 200, 50), (.compact, 200, 40), (.circular, 64, 64)] {
            let size = NSSize(width: width, height: height)
            hud.style = style
            hud.show(.preview, feedback: .change)
            let panel = try #require(hud.panel)
            let frame = panel.frame
            let host = try #require(panel.contentView as? NSHostingView<LevelPopup>)
            #expect(frame.size == size)
            for level in [0.0, 0.06, 0.5, 1.0, Double.nan] {
                hud.show(AudioSnapshot(
                    deviceID: 1, deviceName: String(repeating: "Speakers ", count: 40),
                    channels: [.init(element: 0, value: level)], canSetVolume: true, isMuted: level == 0, canSetMute: true
                ), feedback: .change)
                #expect(panel.contentView === host)
                #expect(panel.frame == frame)
                #expect(panel.ignoresMouseEvents)
            }
        }
    }

    @Test func sideMetersKeepAnUprightFootprintAndStayOnTheSelectedEdge() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.main)
        let hud = HUDPresenter()
        defer { hud.stop() }
        for position in [HUDPosition.left, .right] {
            hud.position = position
            for (style, width, height, inset) in [(HUDStyle.compact, 46, 200, 33), (.classic, 66, 200, 43), (.circular, 64, 64, 10)] {
                hud.style = style
                hud.show(.preview, feedback: .change)
                let panel = try #require(hud.panel)
                let frame = panel.frame
                let visible = screen.visibleFrame
                let gap = position == .left ? frame.minX - visible.minX : visible.maxX - frame.maxX
                #expect(abs(gap - CGFloat(inset)) <= 1)
                #expect(abs(frame.midY - screen.frame.midY) <= 1)
                #expect(frame.size == NSSize(width: width, height: height))
                hud.showKeyboard(0, isPreview: false)
                #expect(panel.frame == frame)
                hud.showBrightness(.preview, isPreview: true)
                let previewGap = position == .left ? panel.frame.minX - visible.minX : visible.maxX - panel.frame.maxX
                #expect(abs(previewGap - gap) <= 1)
                #expect(panel.ignoresMouseEvents)
            }
            hud.showMedia(PlaybackController(), origin: .preview, on: screen)
            let player = try #require(hud.panel)
            #expect(abs(player.frame.midX - screen.visibleFrame.midX) <= 1)
            #expect(!player.ignoresMouseEvents)
        }
    }

    @Test func allNinePlacementsRespectDisplayOffsetsAndDock() {
        let display = CGRect(x: -1280, y: 120, width: 1280, height: 800)
        let visible = CGRect(x: -1210, y: 120, width: 1210, height: 770)
        func check(_ position: HUDPosition, _ x: CGFloat, _ y: CGFloat) {
            let size = position.isSide ? CGSize(width: 46, height: 200) : CGSize(width: 200, height: 40)
            let frame = position.levelFrame(size: size, screen: display, visible: visible, style: .compact)
            #expect(frame.origin == CGPoint(x: x, y: y))
            #expect(visible.contains(frame))
        }
        check(.left, -1177, 420)
        check(.center, -705, 485)
        check(.right, -79, 420)
        check(.topLeft, -1200, 840)
        check(.top, -705, 840)
        check(.topRight, -210, 840)
        check(.bottomLeft, -1200, 130)
        check(.bottom, -705, 130)
        check(.bottomRight, -210, 130)
    }

    @Test(arguments: HUDMotion.allCases)
    func extraVolumePressReservesRoomWithoutMovingTheRestingMeter(motion: HUDMotion) throws {
        _ = NSApplication.shared
        let hud = HUDPresenter()
        defer { hud.stop() }
        hud.motion = motion
        let full = AudioSnapshot(
            deviceID: 1, deviceName: "Output", channels: [.init(element: 0, value: 1)],
            canSetVolume: true, isMuted: false, canSetMute: true
        )
        for (style, position) in [(HUDStyle.compact, HUDPosition.right), (.classic, .topLeft), (.circular, .center), (.notch, .top)] {
            hud.style = style
            hud.position = position
            hud.show(full, feedback: .change)
            let panel = try #require(hud.panel)
            let host = try #require(panel.contentView as? NSHostingView<LevelPopup>)
            let normal = panel.frame
            #expect(host.rootView.limitPress == nil)
            hud.show(full, feedback: .upperLimit)
            let first = host.rootView.limitPress
            let margin = host.rootView.stretchMargin
            #expect(panel.frame.insetBy(dx: margin.width, dy: margin.height) == normal)
            hud.show(full, feedback: .upperLimit)
            #expect(host.rootView.meter.motion == motion)
            if motion.isReduced(system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
                #expect(first == nil && host.rootView.limitPress == nil && margin == .zero)
            } else {
                #expect(first != nil && first != host.rootView.limitPress)
                #expect((margin == .zero) == (style == .notch))
            }
            hud.show(full, feedback: .change)
            #expect(panel.frame == normal && host.rootView.limitPress == nil)
        }
    }

    @Test func anotherKeyDuringExitKeepsTheSameMeterAlive() async throws {
        _ = NSApplication.shared
        let hud = HUDPresenter()
        defer { hud.stop() }
        hud.duration = 0.5
        hud.motion = .animate
        hud.style = .compact
        hud.showKeyboard(0.1, isPreview: false)
        let host = try #require(hud.panel?.contentView as? NSHostingView<LevelPopup>)
        try await Task.sleep(for: .milliseconds(430))
        hud.showKeyboard(0.9, isPreview: false)
        #expect(hud.panel?.contentView === host)
        #expect(!host.rootView.dismissing)
        try await Task.sleep(for: .milliseconds(180))
        #expect(hud.isVisible)
        hud.stop()
        #expect(!hud.isVisible)
    }

    @Test func durationAndPlacementApplyWithoutHardwareWrites() async throws {
        _ = NSApplication.shared
        let presenter = HUDPresenter()
        presenter.duration = 0.5
        for position in HUDPosition.allCases {
            presenter.position = position
            presenter.show(.preview, feedback: .preview)
            #expect(presenter.isVisible)
            presenter.stop()
        }
        presenter.show(.preview, feedback: .preview)
        try await Task.sleep(nanoseconds: 650_000_000)
        #expect(!presenter.isVisible)
    }
}
