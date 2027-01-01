import AppKit
@testable import OpenMedia
import OpenMediaCore
import SwiftUI
import Testing

@Suite(.serialized) @MainActor
struct RenderingTests {
    @Test func hudRendersInBothAppearances() async throws {
        for dark in [false, true] {
            try await capture(
                HUDView(snapshot: .preview, isPreview: true), dark: dark,
                size: NSSize(width: 340, height: 110), name: "hud"
            )
        }
    }

    @Test func levelStylesShowZeroLowHalfFullAndUnavailable() async throws {
        let levels = [0.0, 0.0625, 0.5, 1.0, Double.nan]
        for dark in [false, true] {
            let samples = HStack(spacing: 16) {
                ForEach(levels.indices, id: \.self) { index in
                    let value = levels[index]
                    VStack(spacing: 18) {
                        ForEach(HUDStyle.allCases, id: \.self) { style in
                            sampleMeter(style: style, value: value)
                        }
                    }
                }
            }
            .padding(18)
            .background(LinearGradient(colors: [.indigo, .teal], startPoint: .topLeading, endPoint: .bottomTrailing))
            try await capture(samples, dark: dark, size: NSSize(width: 1100, height: 274), name: "levels")
        }
    }

    @Test func sideMetersRenderUprightWithBottomUpFill() async throws {
        let levels = [0.0, 0.0625, 0.5, 1.0, Double.nan]
        for dark in [false, true] {
            let samples = HStack(spacing: 18) {
                ForEach(levels.indices, id: \.self) { index in
                    sampleMeter(style: .classic, value: levels[index], position: .left)
                    sampleMeter(style: .compact, value: levels[index], position: .right)
                }
            }
            .padding(18)
            .background(LinearGradient(colors: [.indigo, .teal], startPoint: .topLeading, endPoint: .bottomTrailing))
            try await capture(samples, dark: dark, size: NSSize(width: 1040, height: 236), name: "side-levels")
        }
    }

    @Test func compactHalfLevelFillsTheLowerHalfOnBothEdges() throws {
        for position in [HUDPosition.left, .right] {
            let meter = sampleMeter(style: .compact, value: 0.5, position: position)
            let renderer = ImageRenderer(content: meter.background(.white))
            renderer.scale = 1
            let bitmap = try NSBitmapImageRep(cgImage: #require(renderer.cgImage))
            let upper = try #require(bitmap.colorAt(x: 23, y: 50)?.usingColorSpace(.deviceRGB))
            let lower = try #require(bitmap.colorAt(x: 23, y: 150)?.usingColorSpace(.deviceRGB))
            #expect(lower.brightnessComponent > upper.brightnessComponent + 0.4)
        }
    }

    func sampleMeter(
        style: HUDStyle, value: Double, position: HUDPosition = .bottom, transport: AudioSnapshot.Transport = .other
    ) -> HUDView {
        var meter = HUDView(snapshot: AudioSnapshot(
            deviceID: 1, deviceName: "Output", transport: transport, channels: [.init(element: 0, value: value)],
            canSetVolume: true, isMuted: value == 0, canSetMute: true
        ), isPreview: false)
        meter.style = style
        meter.position = position
        return meter
    }

    @Test func brightnessHUDRendersInBothAppearances() async throws {
        for dark in [false, true] {
            try await capture(
                HUDView(brightness: .preview, isPreview: true), dark: dark,
                size: NSSize(width: 340, height: 110), name: "brightness"
            )
        }
    }

    @Test func notchMeterRendersAroundTheCameraGap() async throws {
        var meter = HUDView(snapshot: .preview, isPreview: false)
        meter.style = .notch
        let housing = try #require(CameraHousing(
            left: CGRect(x: 0, y: 924, width: 645.5, height: 32),
            right: CGRect(x: 824.5, y: 924, width: 645.5, height: 32)
        ))
        meter.housing = housing
        for label in [false, true] {
            meter.showMeterPercentage = label
            let size = NSSize(width: 360, height: 85)
            let scene = meter.frame(width: size.width, height: size.height, alignment: .top)
                .background(Color(nsColor: .darkGray))
            try await capture(scene, dark: true, size: size, name: label ? "notch-meter-percent" : "notch-meter")
        }
    }

    @Test func mediaPopupRendersWithoutPlayerAccess() async throws {
        for dark in [false, true] {
            try await capture(
                MediaPopup(player: PlaybackController(), preview: true, close: {})
                    .padding(14).modifier(HUDBackground(style: .notch, glass: false)),
                dark: dark, size: NSSize(width: 360, height: 170), name: "now-playing"
            )
        }
    }

    @Test func liveTransportAndCompactTrackFitWithoutPlayerAccess() async throws {
        let player = PlaybackController(resolve: { _ in 12 }, perform: { _, _, _, _, _, _ in .preview })
        player.select(.music)
        defer { player.select(.off) }
        for _ in 0 ..< 100 where player.track == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(player.track != nil)
        let expanded = MediaPopup(player: player, preview: false, close: {})
            .padding(14).modifier(HUDBackground(style: .notch, glass: false, attached: true))
        let compact = CompactMediaPopup(player: player, preview: false, expand: {}, close: {})
            .modifier(HUDBackground(style: .notch, glass: false, attached: true))
        try await capture(expanded, dark: true, size: NSSize(width: 300, height: 160), name: "expanded")
        try await capture(compact, dark: true, size: NSSize(width: 240, height: 55), name: "compact")
    }

    @Test func settingsTabsRenderWithoutChangingHardwareOrSound() async throws {
        let backend = MenuPreviewBackend()
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults, defaultStyle: .notch)
        let nativeHUD = NativeHUDController()
        var soundWrites = 0
        let sound = SystemSoundSettings(read: { false }, write: { _ in soundWrites += 1 })
        let audio = AudioController(backend: backend) { _, _ in }
        let brightness = BrightnessController(backend: backend) { _, _ in }
        audio.start()
        defer { audio.stop(); brightness.stop(); nativeHUD.stop() }
        for dark in [false, true] {
            for tab in SettingsPage.allCases {
                try await capture(
                    SettingsView(
                        settings: settings, nativeHUD: nativeHUD, sound: sound, audio: audio,
                        brightness: brightness, playback: PlaybackController(), keyboard: KeyboardController(),
                        external: ExternalFeedback(), keys: DirectKeys(), showMedia: { _ in }, navigation: SettingsNavigation(tab)
                    ), dark: dark, size: NSSize(width: 728, height: 580), name: "settings-\(tab)"
                )
                #expect(backend.writes == 0)
                #expect(soundWrites == 0)
                #expect(!nativeHUD.isActive)
            }
        }
        let presenter = SettingsPresenter()
        let view = SettingsView(
            settings: settings, nativeHUD: nativeHUD, sound: sound, audio: audio, brightness: brightness,
            playback: PlaybackController(), keyboard: KeyboardController(), external: ExternalFeedback(), keys: DirectKeys(),
            showMedia: { _ in }, navigation: presenter.navigation
        )
        let originalPolicy = NSApp.activationPolicy()
        presenter.show(view)
        if originalPolicy == .accessory { #expect(NSApp.activationPolicy() == .regular) }
        presenter.navigation.page = .player
        presenter.show(view)
        #expect(presenter.navigation.page == .player)
        presenter.show(view, page: .audio)
        #expect(presenter.navigation.page == .audio)
        #expect(presenter.isVisible)
        presenter.close()
        #expect(NSApp.activationPolicy() == originalPolicy)
        settings.replaceSystemHUD = true
        presenter.show(view)
        #expect(presenter.navigation.page == .input)
        #expect(!nativeHUD.isActive)
        presenter.close()
        #expect(!presenter.isVisible)
        #expect(soundWrites == 0)
    }

    @Test func permissionGuideListsEveryStep() async throws {
        let manual = KeyAccess(OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))
        for dark in [false, true] {
            for renewing in [false, true] {
                let form = Form { Section("Status") { KeyAccessGuide(access: manual, renewing: renewing) {} } }.formStyle(.grouped)
                try await capture(form, dark: dark, size: NSSize(width: 553, height: 560), name: renewing ? "key-access-again" : "key-access")
            }
        }
    }

    @Test func recoveryActionIsVisibleWithoutWritingSystemState() async throws {
        let backend = MenuPreviewBackend()
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let guardProcess = RecoveryPreviewGuard()
        let native = NativeHUDController(
            supported: { true },
            makeProcess: { guardProcess },
            restore: { throw CocoaError(.fileWriteUnknown) }
        )
        let audio = AudioController(backend: backend) { _, _ in }
        let brightness = BrightnessController(backend: backend) { _, _ in }
        let sound = SystemSoundSettings(read: { false }, write: { _ in Issue.record("Unexpected sound write") })
        let presenter = SettingsPresenter()
        let view = SettingsView(
            settings: AppSettings(defaults: defaults), nativeHUD: native, sound: sound, audio: audio,
            brightness: brightness, playback: PlaybackController(), keyboard: KeyboardController(),
            external: ExternalFeedback(), keys: DirectKeys(), showMedia: { _ in }, navigation: presenter.navigation
        )
        presenter.show(view)
        presenter.navigation.page = .general
        native.setEnabled(true)
        guardProcess.failAfterReady()
        #expect(native.restorationRequired)
        presenter.show(view, page: .audio)
        #expect(presenter.navigation.page == .input)
        defer { presenter.close() }
        for dark in [false, true] {
            try await capture(
                view, dark: dark, size: NSSize(width: 728, height: 580), name: "settings-recovery"
            )
        }
        native.stop()
        #expect(backend.writes == 0)
    }

    @Test func presenterCancelsOldHideDeadline() async throws {
        let presenter = HUDPresenter()
        presenter.show(.preview, feedback: .preview)
        try await Task.sleep(nanoseconds: 800_000_000)
        presenter.show(.preview, feedback: .preview)
        try await Task.sleep(nanoseconds: 650_000_000)
        #expect(presenter.isVisible)
        presenter.stop()
        #expect(!presenter.isVisible)
        try await Task.sleep(nanoseconds: 750_000_000)
        #expect(!presenter.isVisible)
    }

    func capture(_ content: some View, dark: Bool, size: NSSize, name: String) async throws {
        _ = NSApplication.shared
        #expect(!NSScreen.screens.isEmpty)
        let view = NSHostingView(
            rootView: content.background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, dark ? .dark : .light)
        )
        view.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
        defer { window.close() }
        try await Task.sleep(nanoseconds: 150_000_000)
        view.layoutSubtreeIfNeeded()
        let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
        let png = try #require(image.representation(using: .png, properties: [:]))
        #expect(png.count > 100)
        if let directory = ProcessInfo.processInfo.environment["OPENMEDIA_TEST_ARTIFACTS"] {
            let folder = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try png.write(to: folder.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
    }
}

extension RenderingTests {
    @Test func sideNotchLeavesTheCameraClearAndShowsTheSelectedThickness() async throws {
        let housing = try #require(CameraHousing(
            left: CGRect(x: 0, y: 924, width: 645.5, height: 32),
            right: CGRect(x: 824.5, y: 924, width: 645.5, height: 32)
        ))
        for thickness in [2, 5, 10] {
            var meter = sampleMeter(style: .notch, value: 0.5)
            meter.notchLayout = .sides
            meter.notchThickness = Double(thickness)
            meter.housing = housing
            let renderer = ImageRenderer(content: meter)
            renderer.scale = 2
            let image = try NSBitmapImageRep(cgImage: #require(renderer.cgImage))
            let halfGap = Int(housing.rect.width)
            let left = image.pixelsWide / 2 - halfGap
            let right = image.pixelsWide / 2 + halfGap
            func bright(_ x: Int, _ y: Int) -> Bool {
                (image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 0) > 0.5
            }
            #expect(image.pixelsHigh == 64)
            #expect((0 ..< left).contains { bright($0, 32) })
            #expect(!(left ..< right).contains { bright($0, 32) })
            #expect(!bright(right + 102, 32))
            let pixels = (0 ..< image.pixelsHigh).filter { bright(right + 40, $0) }
            #expect(abs(pixels.count - 2 * thickness) <= 1)
            try await capture(meter, dark: true, size: NSSize(width: 420, height: 32), name: "notch-sides-\(thickness)")
        }
    }
}

@MainActor
struct DiagnosticsTests {
    @Test func diagnosticsUsesAvailableStateWithoutDisclosingDeviceOrTrackDetails() async throws {
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.volumeSource = .direct
        settings.hudMotion = .animate
        settings.replaceSystemHUD = true
        settings.preferredDisplayUUID = "private-display-id"
        settings.playerSource = .music
        let backend = MenuPreviewBackend()
        let audio = AudioController(backend: backend) { _, _ in }
        let brightness = BrightnessController(backend: backend) { _, _ in }
        let player = PlaybackController(resolve: { _ in 12 }, perform: { _, _, _, _, _, _ in .preview })
        audio.start()
        brightness.start()
        player.select(.music)
        defer { audio.stop(); brightness.stop(); player.select(.off) }
        for _ in 0 ..< 100 where player.track == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(player.track != nil)
        let view = DiagnosticsSection(
            settings: settings, native: NativeHUDController(defaults: defaults), keys: DirectKeys(), audio: audio,
            brightness: brightness, keyboard: KeyboardController(), playback: player
        )
        let text = view.reportText
        #expect(text.contains("Volume keys: OpenMedia\n"))
        #expect(text.contains("Hide macOS indicators: Paused by OpenMedia key handling"))
        #expect(text.contains("\(KeyAccess.current.page):"))
        #expect(text.contains("Motion: Animate (animated)"))
        #expect(text.contains("Volume writable, mute writable"))
        #expect(text.contains("Apple Music, playing"))
        #expect(!text.contains("Preview output") && !text.contains("Preview display") && !text.contains("private-display-id"))
        #expect(!text.contains(PlayingTrack.preview.title) && !text.contains(PlayingTrack.preview.artist))
        #expect(backend.writes == 0)
    }
}

@MainActor
private final class RecoveryPreviewGuard: NativeHUDGuardRunning {
    private var receive: (@MainActor @Sendable (NativeHUDGuardEvent) -> Void)?
    func launch(_ receive: @escaping @MainActor @Sendable (NativeHUDGuardEvent) -> Void) throws {
        self.receive = receive
    }

    func heartbeat() throws {}
    func closeInput() {}
    func failAfterReady() {
        receive?(.output(Data("READY\n".utf8)))
        receive?(.eof)
        receive?(.exited)
    }
}

@MainActor
private final class MenuPreviewBackend: AudioBackend, BrightnessBackend {
    var writes = 0
    func start(onChange _: @escaping @MainActor () -> Void) throws {}
    func stop() {}
    func displays() -> [DisplayTarget] {
        [BrightnessSnapshot.preview.target]
    }

    func read(_ target: DisplayTarget) throws -> BrightnessSnapshot {
        BrightnessSnapshot(target: target, value: 0.5)
    }

    func read() throws -> AudioSnapshot {
        AudioSnapshot(
            deviceID: 1, deviceName: "Preview output", channels: [.init(element: 0, value: 0.5)],
            canSetVolume: true, isMuted: false, canSetMute: true
        )
    }

    func setVolume(_: Double, expectedDevice _: UInt32) throws {
        writes += 1
    }

    func setMuted(_: Bool, expectedDevice _: UInt32) throws {
        writes += 1
    }

    func setBrightness(_: Double, expectedDisplay _: DisplayIdentity) throws {
        writes += 1
    }
}
