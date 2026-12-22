import Combine
import Foundation
import OpenMediaCore

@MainActor
final class AppSettings: ObservableObject {
    private let defaults: UserDefaults
    private let defaultStyle: HUDStyle
    var didChange: (() -> Void)?

    @Published var volumeHUDEnabled: Bool {
        didSet { defaults.set(volumeHUDEnabled, forKey: "volumeHUDEnabled"); didChange?() }
    }

    @Published var brightnessHUDEnabled: Bool {
        didSet { defaults.set(brightnessHUDEnabled, forKey: "brightnessHUDEnabled"); didChange?() }
    }

    @Published var volumeSource: InputSource {
        didSet { defaults.set(volumeSource.rawValue, forKey: "volumeSource"); didChange?() }
    }

    @Published var brightnessSource: InputSource {
        didSet { defaults.set(brightnessSource.rawValue, forKey: "brightnessSource"); didChange?() }
    }

    var usesDirectKeys: Bool {
        volumeSource == .direct || brightnessSource == .direct
    }

    /// Whether anything needs the media key tap, and so the macOS permission.
    var needsKeyAccess: Bool { usesDirectKeys || controlBrightnessKeys }

    var wantsGuard: Bool {
        replaceSystemHUD && !usesDirectKeys && (volumeHUDEnabled || brightnessHUDEnabled)
    }

    func accepts(_ adjustment: ExternalAdjustment, from source: InputSource) -> Bool {
        guard source == .betterDisplay || source == .lunar else { return false }
        return adjustment.isBrightness ? brightnessHUDEnabled && brightnessSource == source : volumeHUDEnabled && volumeSource == source
    }

    @Published var keyboardEnabled: Bool {
        didSet { defaults.set(keyboardEnabled, forKey: "keyboardEnabled"); didChange?() }
    }

    @Published var shortcuts: [LevelGroup: LevelShortcuts] {
        didSet {
            for (group, keys) in shortcuts where keys != oldValue[group] {
                defaults.set(try? JSONEncoder().encode(keys), forKey: group.rawValue + "Keys")
            }
            didChange?()
        }
    }

    func showsPopup(_ group: LevelGroup) -> Bool {
        switch group {
        case .sound: volumeHUDEnabled
        case .display: brightnessHUDEnabled
        case .keyboard: keyboardEnabled
        }
    }

    @Published var controlBrightnessKeys: Bool {
        didSet { defaults.set(controlBrightnessKeys, forKey: "controlBrightnessKeys"); didChange?() }
    }

    @Published var replaceSystemHUD: Bool {
        didSet { defaults.set(replaceSystemHUD, forKey: "replaceSystemHUD"); didChange?() }
    }

    @Published var hudDuration: Double {
        didSet {
            let value = Self.bounded(hudDuration)
            if hudDuration != value {
                hudDuration = value
            }
            defaults.set(value, forKey: "hudDuration")
            didChange?()
        }
    }

    @Published var hudPosition: HUDPosition {
        didSet { defaults.set(hudPosition.rawValue, forKey: "hudPosition"); didChange?() }
    }

    @Published var preferredDisplayUUID: String? {
        didSet { defaults.set(preferredDisplayUUID, forKey: "preferredDisplayUUID"); didChange?() }
    }

    @Published var spotifyArtwork: Bool {
        didSet { defaults.set(spotifyArtwork, forKey: "spotifyArtwork"); didChange?() }
    }

    @Published var fullScreenPlayback: FullScreenPlayback {
        didSet { defaults.set(try? JSONEncoder().encode(fullScreenPlayback), forKey: "fullScreenPlayback"); didChange?() }
    }

    @Published var alertDesigns: AlertDesigns {
        didSet { defaults.set(try? JSONEncoder().encode(alertDesigns), forKey: "alertDesigns") }
    }

    @Published var alertPreferences: AlertPreferences {
        didSet { defaults.set(try? JSONEncoder().encode(alertPreferences), forKey: "deviceAlerts"); didChange?() }
    }

    @Published var playerStyle: PlayerStyle {
        didSet { defaults.set(try? JSONEncoder().encode(playerStyle), forKey: "playerStyle"); didChange?() }
    }

    @Published var customPlayerID: String? {
        didSet { defaults.set(customPlayerID, forKey: "customPlayerID"); didChange?() }
    }

    @Published var followChosenApp: Bool {
        didSet { defaults.set(followChosenApp, forKey: "followChosenApp"); didChange?() }
    }

    var unavailablePlayerPreset: Bool {
        guard let saved = defaults.string(forKey: "playerSource") else { return false }
        return PlayerSource(rawValue: saved) == nil
    }

    @Published var playerSource: PlayerSource {
        didSet { defaults.set(playerSource.rawValue, forKey: "playerSource"); didChange?() }
    }

    @Published var hudStyle: HUDStyle {
        didSet { defaults.set(hudStyle.rawValue, forKey: "hudStyle"); didChange?() }
    }

    @Published var hudMotion: HUDMotion {
        didSet { defaults.set(hudMotion.rawValue, forKey: "hudMotion"); didChange?() }
    }

    @Published var hudScreen: HUDScreen {
        didSet { defaults.set(hudScreen.rawValue, forKey: "hudScreen"); didChange?() }
    }

    @Published var showTrackChanges: Bool {
        didSet { defaults.set(showTrackChanges, forKey: "showTrackChanges"); didChange?() }
    }

    @Published var showOnPlay: Bool {
        didSet { defaults.set(showOnPlay, forKey: "showOnPlay"); didChange?() }
    }

    @Published var showOnPause: Bool {
        didSet { defaults.set(showOnPause, forKey: "showOnPause"); didChange?() }
    }

    @Published var showInPlayer: Bool {
        didSet { defaults.set(showInPlayer, forKey: "showInPlayer"); didChange?() }
    }

    func shouldReveal(_ change: PlaybackChange, playerInFront: Bool) -> Bool {
        guard showTrackChanges, !playerInFront || showInPlayer else { return false }
        switch change {
        case .track: return true
        case .play: return showOnPlay
        case .pause: return showOnPause
        }
    }

    @Published var notchLayout: NotchLayout {
        didSet { defaults.set(notchLayout.rawValue, forKey: "notchLayout"); didChange?() }
    }

    @Published var notchThickness: Double {
        didSet {
            let value = NotchLayout.thickness(notchThickness)
            if value != notchThickness { notchThickness = value }
            defaults.set(value, forKey: "notchThickness")
            didChange?()
        }
    }

    @Published var notchPercentage: Bool {
        didSet { defaults.set(notchPercentage, forKey: "notchPercentage"); didChange?() }
    }

    @Published var dockAtNotch: Bool {
        didSet { defaults.set(dockAtNotch, forKey: "dockAtNotch"); didChange?() }
    }

    @Published var revealAtNotch: Bool {
        didSet { defaults.set(revealAtNotch, forKey: "revealAtNotch"); didChange?() }
    }

    @Published var fitMediaWidth: Bool {
        didSet { defaults.set(fitMediaWidth, forKey: "fitMediaWidth"); didChange?() }
    }

    @Published var mediaDuration: Double {
        didSet {
            let value = Self.bounded(mediaDuration)
            if mediaDuration != value {
                mediaDuration = value
            }
            defaults.set(value, forKey: "mediaDuration")
            didChange?()
        }
    }

    @Published var glassEnabled: Bool {
        didSet { defaults.set(glassEnabled, forKey: "glassEnabled"); didChange?() }
    }

    init(defaults: UserDefaults = .standard, defaultStyle: HUDStyle = HUDStyle.displayDefault) {
        self.defaults = defaults
        self.defaultStyle = defaultStyle
        notchLayout = NotchLayout(rawValue: defaults.string(forKey: "notchLayout") ?? "") ?? .below
        notchThickness = NotchLayout.thickness(defaults.object(forKey: "notchThickness") as? Double ?? NotchLayout.defaultThickness)
        notchPercentage = defaults.bool(forKey: "notchPercentage")
        dockAtNotch = defaults.bool(forKey: "dockAtNotch")
        spotifyArtwork = defaults.bool(forKey: "spotifyArtwork")
        let legacy = InputSource(rawValue: defaults.string(forKey: "externalSource") ?? "") ?? .system
        let fallback: InputSource = legacy == .direct ? .system : legacy
        volumeSource = InputSource(rawValue: defaults.string(forKey: "volumeSource") ?? "") ?? fallback
        brightnessSource = InputSource(rawValue: defaults.string(forKey: "brightnessSource") ?? "") ?? fallback
        showOnPlay = defaults.object(forKey: "showOnPlay") as? Bool ?? true
        showOnPause = defaults.object(forKey: "showOnPause") as? Bool ?? true
        showInPlayer = defaults.bool(forKey: "showInPlayer")
        revealAtNotch = defaults.bool(forKey: "revealAtNotch")
        fitMediaWidth = defaults.bool(forKey: "fitMediaWidth")
        keyboardEnabled = defaults.bool(forKey: "keyboardEnabled")
        controlBrightnessKeys = defaults.bool(forKey: "controlBrightnessKeys")
        shortcuts = Dictionary(uniqueKeysWithValues: LevelGroup.allCases.map { group in
            let saved = defaults.data(forKey: group.rawValue + "Keys").flatMap { try? JSONDecoder().decode(LevelShortcuts.self, from: $0) }
            return (group, saved ?? .standard(group))
        })
        followChosenApp = defaults.bool(forKey: "followChosenApp")
        fullScreenPlayback = defaults.data(forKey: "fullScreenPlayback").flatMap {
            try? JSONDecoder().decode(FullScreenPlayback.self, from: $0)
        } ?? FullScreenPlayback()
        alertDesigns = defaults.data(forKey: "alertDesigns").flatMap {
            try? JSONDecoder().decode(AlertDesigns.self, from: $0)
        } ?? AlertDesigns()
        alertPreferences = defaults.data(forKey: "deviceAlerts").flatMap {
            try? JSONDecoder().decode(AlertPreferences.self, from: $0)
        } ?? AlertPreferences()
        customPlayerID = defaults.string(forKey: "customPlayerID")
        playerStyle = defaults.data(forKey: "playerStyle").flatMap { try? JSONDecoder().decode(PlayerStyle.self, from: $0) } ?? PlayerStyle()
        playerSource = PlayerSource(rawValue: defaults.string(forKey: "playerSource") ?? "") ?? .off
        hudStyle = HUDStyle(rawValue: defaults.string(forKey: "hudStyle") ?? "") ?? defaultStyle
        hudMotion = HUDMotion(rawValue: defaults.string(forKey: "hudMotion") ?? "") ?? .system
        hudScreen = HUDScreen(rawValue: defaults.string(forKey: "hudScreen") ?? "") ?? .active
        showTrackChanges = defaults.object(forKey: "showTrackChanges") as? Bool ?? true
        mediaDuration = Self.bounded(defaults.object(forKey: "mediaDuration") as? Double ?? 2)
        glassEnabled = defaults.bool(forKey: "glassEnabled")
        volumeHUDEnabled = defaults.object(forKey: "volumeHUDEnabled") as? Bool ?? true
        brightnessHUDEnabled = defaults.object(forKey: "brightnessHUDEnabled") as? Bool ?? true
        replaceSystemHUD = defaults.object(forKey: "replaceSystemHUD") as? Bool ?? false
        hudDuration = Self.bounded(defaults.object(forKey: "hudDuration") as? Double ?? 1.3)
        hudPosition = HUDPosition(rawValue: defaults.string(forKey: "hudPosition") ?? "") ?? .bottom
        preferredDisplayUUID = defaults.string(forKey: "preferredDisplayUUID")
    }

    func resetAppearanceAndPlayer() {
        let notify = didChange
        didChange = nil
        hudStyle = defaultStyle
        hudMotion = .system
        notchLayout = .below
        notchThickness = NotchLayout.defaultThickness
        notchPercentage = false
        dockAtNotch = false
        hudScreen = .active
        hudPosition = .bottom
        hudDuration = 1.3
        glassEnabled = false
        playerSource = .off
        customPlayerID = nil
        followChosenApp = false
        playerStyle = PlayerStyle()
        fullScreenPlayback = FullScreenPlayback()
        alertDesigns = AlertDesigns()
        spotifyArtwork = false
        showTrackChanges = true
        showOnPlay = true
        showOnPause = true
        showInPlayer = false
        revealAtNotch = false
        fitMediaWidth = false
        mediaDuration = 2
        didChange = notify
        notify?()
    }

    private static func bounded(_ value: Double) -> Double {
        value.isFinite ? min(5, max(0.5, value)) : 1.3
    }
}
