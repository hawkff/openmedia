import AppKit
import Combine
import SwiftUI

@main @MainActor
struct OpenMediaApp {
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, PopupIntentHandling {
    // Focus lookup can stall. Keep track details private without silencing level keys.
    private(set) var focusHidden: Set<PopupGroup> = [.media]
    private var focusUpdated = false
    private var reopened: ContinuousClock.Instant?
    let settings: AppSettings
    let nativeHUD: NativeHUDController
    private let audioBackend: any AudioBackend
    let hud = HUDPresenter()
    private let keyboard = KeyboardController()
    private let external = ExternalFeedback()
    private let keys = DirectKeys()
    private let hotKeys = LevelHotKeys()
    private var displayReady = false
    private var displayWatch: AnyCancellable?
    private let notch = NotchHover()
    private let alerts = DeviceAlerts()
    private let playback = PlaybackController()
    private let settingsPresenter = SettingsPresenter()
    private lazy var sound = SystemSoundSettings()
    private lazy var statusMenu = StatusMenuController(
        audio: controller, playback: playback,
        inputWarning: { [weak self] in
            guard let self else { return nil }
            if nativeHUD.restorationRequired { return "Review Indicator Recovery…" }
            if settings.needsKeyAccess, let attention = keys.state.attention { return attention }
            return nil
        },
        settings: { [weak self] page in self?.showSettings(page) },
        quit: { NSApplication.shared.terminate(nil) }
    )

    init(defaults: UserDefaults = .standard, audioBackend: any AudioBackend = CoreAudioBackend()) {
        settings = AppSettings(defaults: defaults)
        nativeHUD = NativeHUDController(defaults: defaults)
        self.audioBackend = audioBackend
        super.init()
    }

    lazy var controller = AudioController(backend: audioBackend) { [weak self] snapshot, feedback in
        guard let self, feedback == .preview || (settings.volumeHUDEnabled && !focusHidden.contains(.volume)) else { return }
        hud.show(snapshot, feedback: feedback)
    }

    lazy var brightness = BrightnessController(
        backend: NativeBrightnessBackend(), preferredDisplayUUID: settings.preferredDisplayUUID,
        selectionChanged: { [weak self] identity in self?.settings.preferredDisplayUUID = identity?.uuid },
        present: { [weak self] snapshot, preview in
            guard let self, preview || (settings.brightnessHUDEnabled && !focusHidden.contains(.display)) else { return }
            hud.showBrightness(snapshot, isPreview: preview)
        }
    )

    func applicationDidFinishLaunching(_: Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)
        statusMenu.install(preferences: settings)
        AppDiagnostic.record("Application started")
        settings.didChange = { [weak self] in self?.applySettings() }
        nativeHUD.didChange = { [weak self] in
            guard let self else { return }
            let status = nativeHUD.statusMessage
            AppDiagnostic.record("Native indicators: \(status)")
            updateObservation()
        }
        connectPopups()
        connectLevels()
        controller.start()
        applySettings()
        if !isStartupProbe {
            Task {
                let current = try? await OpenMediaFocus.current
                if !focusUpdated {
                    applyFocus(current?.hidden ?? [])
                }
            }
        }
        #if DEBUG
            if CommandLine.arguments.contains("--menu-bar-probe") {
                runMenuProbe()
                return
            }
            if CommandLine.arguments.contains("--smoke-test") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    print("OpenMedia startup probe completed")
                    NSApplication.shared.terminate(nil)
                }
                return
            }
        #endif
        if !isStartupProbe, !UserDefaults.standard.bool(forKey: "settingsIntroduced") {
            showSettings()
            UserDefaults.standard.set(true, forKey: "settingsIntroduced")
        }
    }

    private func connectPopups() {
        hud.willCoverCamera = { [weak self] in self?.notch.hideStrip() }
        alerts.present = { [weak self] alert in
            guard let self, !focusHidden.contains(.alerts) else { return true }
            guard !hud.isVisible else { return false }
            hud.showAlert(alert, design: settings.alertDesigns[alert.source])
            return true
        }
        alerts.preview = { [weak self] alert in
            guard let self else { return }
            hud.showAlert(alert, design: settings.alertDesigns[alert.source])
        }
        connectKeys()
        connectPlayback()
    }

    private func connectKeys() {
        keys.resolve = { [weak self] key in
            guard let self else { return nil }
            if key.group == .display { return settings.brightnessSource == .direct ? brightness.directAction() : nil }
            if key.group == .keyboard {
                guard settings.controlBrightnessKeys, NativeBrightnessBackend.supportsCurrentOS else { return nil }
                guard keyboard.error == nil else {
                    // Leave this press to macOS and check whether the next one can work.
                    DispatchQueue.main.async { [weak self] in self?.keyboard.refresh() }
                    return nil
                }
                return { [weak self] step in self?.press(HotKey(key: key, shortcut: KeyShortcut(0, [], ""), exclusive: true, hardware: true), step) }
            }
            guard settings.volumeSource == .direct, let action = controller.directAction(for: key) else { return nil }
            return { [weak self] step in
                if self?.settings.volumeSource == .direct { action(step) }
            }
        }
    }

    private func connectPlayback() {
        playback.onChange = { [weak self] in
            guard let self else { return }
            updateNotch()
            hud.refreshMediaWidth(playback)
        }
        playback.onReveal = { [weak self] change in
            guard let self else { return }
            if notch.holdsCover(for: playback) { return }
            // A player without a bundle identifier can only be matched by its process.
            let app = NSWorkspace.shared.frontmostApplication
            let front = playback.activeBundleID.map { $0 == app?.bundleIdentifier }
                ?? playback.pid.map { $0 == app?.processIdentifier } ?? false
            guard !focusHidden.contains(.media), settings.shouldReveal(change, playerInFront: front) else { return }
            hud.showMedia(playback, origin: .banner)
        }
        playback.onClear = { [weak self] in
            self?.hud.stopMedia()
            self?.updateNotch()
        }
    }

    private func connectLevels() {
        displayWatch = brightness.$snapshot.combineLatest(brightness.$errorMessage)
            .map { snapshot, error in snapshot != nil && error == nil }.removeDuplicates()
            .sink { [weak self] ready in
                self?.displayReady = ready
                self?.updateHotKeys()
            }
        hotKeys.press = { [weak self] hotKey, repeating in
            self?.press(hotKey, hotKey.key.step(fine: hotKey.fine), repeating: repeating)
        }
        keyboard.present = { [weak self] value, preview in
            guard let self, preview || (settings.keyboardEnabled && !focusHidden.contains(.keyboard)) else { return }
            hud.showKeyboard(value, isPreview: preview)
        }
        external.received = { [weak self] source, event in
            guard let self else { return }
            if settings.accepts(event, from: source), !focusHidden.contains(event.isBrightness ? .display : .volume) {
                hud.showExternal(event)
            }
        }
    }

    private func press(_ hotKey: HotKey, _ step: Double, repeating: Bool = false) {
        if !repeating { AppDiagnostic.record("Pressed \(hotKey.hardware ? "Mac key" : "shortcut"): \(hotKey.key.group.name), \(hotKey.key.title)") }
        switch hotKey.key.group {
        case .sound: controller.directAction(for: hotKey.key)?(step)
        case .display: brightness.directAction()?(step)
        case .keyboard:
            let before = keyboard.error
            keyboard.step(step)
            if let error = keyboard.error, error != before { AppDiagnostic.record("Keyboard brightness: \(error)") }
        }
    }

    func setPopup(_ group: PopupGroup, enabled: Bool) {
        switch group {
        case .volume: settings.volumeHUDEnabled = enabled
        case .display: settings.brightnessHUDEnabled = enabled
        case .keyboard: settings.keyboardEnabled = enabled
        case .media: settings.showTrackChanges = enabled
        case .alerts: settings.alertPreferences.enabled = enabled
        }
    }

    func showCurrentTrack(seconds: Double?) throws {
        guard playback.track != nil else { throw PopupIntentError.playerUnavailable(playback.message) }
        hud.showMedia(playback, seconds: seconds, expanded: true)
    }

    func applyFocus(_ hidden: Set<PopupGroup>) {
        focusUpdated = true
        if !hidden.isSubset(of: focusHidden) {
            hud.stop()
        }
        focusHidden = hidden
        updateNotch()
    }

    func showSettings(_ page: SettingsPage? = nil) {
        settingsPresenter.show(SettingsView(
            settings: settings, nativeHUD: nativeHUD, sound: sound,
            audio: controller, brightness: brightness, playback: playback, keyboard: keyboard, external: external, keys: keys,
            showMedia: { [weak self] preview in
                guard let self else { return }
                hud.showMedia(playback, origin: preview ? .preview : .manual, expanded: true)
            },
            navigation: settingsPresenter.navigation, alerts: alerts, hotKeys: hotKeys
        ), page: page)
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        reopened = .now
        showSettingsAfterReopen()
        return false
    }

    func applicationDidBecomeActive(_: Notification) {
        showSettingsAfterReopen()
    }

    /// macOS also reopens the app in the background to deliver a Focus filter. Only opening it by hand brings it to the front.
    private func showSettingsAfterReopen() {
        guard NSApplication.shared.isActive, let reopened, .now - reopened < .seconds(1) else { return }
        self.reopened = nil
        showSettings()
    }

    func applicationWillTerminate(_: Notification) {
        displayWatch = nil
        notch.stop()
        alerts.stop()
        keys.stop()
        hotKeys.stop()
        external.stop()
        playback.select(.off)
        nativeHUD.stop()
        controller.stop()
        brightness.stop()
        settingsPresenter.close()
        statusMenu.stop()
        hud.stop()
        #if DEBUG
            if CommandLine.arguments.contains("--menu-bar-probe") {
                print("OpenMedia clean termination probe completed")
            }
        #endif
    }

    private var isStartupProbe: Bool {
        CommandLine.arguments.contains("--startup-probe") || CommandLine.arguments.contains("--smoke-test")
            || CommandLine.arguments.contains("--menu-bar-probe")
    }
}

extension AppDelegate {
    #if DEBUG
        private func runMenuProbe() {
            statusMenu.onMenuOpen = { [weak self] in
                guard let self else { return }
                print("OpenMedia native menu probe opened")
                fflush(nil)
                let timer = Timer(timeInterval: 0.2, target: self, selector: #selector(finishMenuProbe), userInfo: nil, repeats: false)
                RunLoop.main.add(timer, forMode: .common)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                self.statusMenu.statusItem?.button?.performClick(nil)
            }
        }

        @objc private func finishMenuProbe() {
            statusMenu.menu.cancelTracking()
            DispatchQueue.main.async {
                self.activateProbeItem(.settings) {
                    guard self.settingsPresenter.isVisible else { exit(3) }
                    print("OpenMedia settings probe completed")
                    fflush(nil)
                    self.activateProbeItem(.quit, then: {})
                }
            }
        }

        private func activateProbeItem(_ command: StatusMenuCommand, then verify: @escaping @MainActor @Sendable () -> Void) {
            guard let item = statusMenu.menu.item(withTag: command.rawValue) else { exit(4) }
            statusMenu.menu.performActionForItem(at: statusMenu.menu.index(of: item))
            DispatchQueue.main.async { verify() }
        }
    #endif

    private func applySettings() {
        hud.duration = settings.hudDuration
        hud.position = settings.hudPosition
        hud.style = settings.hudStyle
        hud.motion = settings.hudMotion
        hud.screenPolicy = settings.hudScreen
        hud.glass = settings.glassEnabled
        hud.notchLayout = settings.notchLayout
        hud.notchThickness = settings.notchThickness
        hud.notchPercentage = settings.notchPercentage
        hud.mediaDuration = settings.mediaDuration
        hud.fitMediaWidth = settings.fitMediaWidth
        hud.fullScreenPlayback = settings.fullScreenPlayback
        hud.playerStyle = settings.playerStyle
        if !isStartupProbe { alerts.configure(settings.alertPreferences) }
        external.select(isStartupProbe ? [] : [settings.volumeSource, settings.brightnessSource])
        playback.select(
            isStartupProbe ? .off : settings.playerSource, customBundleID: settings.customPlayerID, followsApp: settings.followChosenApp
        )
        playback.allowSpotifyArtwork(!isStartupProbe && settings.spotifyArtwork)
        nativeHUD.setEnabled(!isStartupProbe && settings.wantsGuard)
        keys.setEnabled(!isStartupProbe && settings.needsKeyAccess)
        updateHotKeys()
        updateNotch()
        updateObservation()
    }

    private func updateNotch() {
        let enabled = settings.hudStyle == .notch && playback.track != nil && !focusHidden.contains(.media)
        notch.update(
            player: playback, policy: settings.hudScreen, dock: enabled && settings.dockAtNotch,
            expand: enabled && settings.revealAtNotch, hud: hud
        )
    }

    private func updateHotKeys() {
        let works = NativeBrightnessBackend.supportsCurrentOS
        hotKeys.select(isStartupProbe ? [] : settings.hotKeys(brightnessWorks: works, displayReady: displayReady))
    }

    private func updateObservation() {
        let observe = nativeHUD.isActive && settings.wantsGuard
        controller.observeSystemChanges = observe && settings.volumeHUDEnabled && settings.volumeSource == .system
        brightness.setSystemObservation(
            observe && settings.brightnessHUDEnabled && settings.brightnessSource == .system,
            // An unsupported macOS version can never return a reading, so don't poll for one.
            direct: !isStartupProbe && (settings.brightnessSource == .direct || settings.shortcuts[.display]?.enabled == true)
                && NativeBrightnessBackend.supportsCurrentOS
        )
    }
}
