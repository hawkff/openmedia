import Foundation
@testable import OpenMedia
import OpenMediaCore
import Testing

@MainActor
struct AppSettingsTests {
    @Test func retiredPlayerRequiresAnExplicitChoiceAndNeverWidensTheFilter() throws {
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("Former player", forKey: "playerSource")
        defaults.set("test.other", forKey: "customPlayerID")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.unavailablePlayerPreset && settings.playerSource == .off)
        #expect(defaults.string(forKey: "playerSource") == "Former player")
        settings.customPlayerID = "test.picked"
        settings.playerSource = .custom
        let restored = AppSettings(defaults: defaults)
        #expect(!restored.unavailablePlayerPreset && restored.playerSource == .custom)
        #expect(restored.customPlayerID == "test.picked")
    }

    @Test func safeDefaultsAndPersistence() throws {
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        #expect(!settings.replaceSystemHUD)
        #expect(settings.volumeHUDEnabled && settings.brightnessHUDEnabled)
        #expect(settings.playerSource == .off)
        // A new song must not open the notch unless someone asks for it.
        #expect(!settings.showTrackChanges && !settings.shouldReveal(.track, playerInFront: false))
        #expect(settings.hudStyle == HUDStyle.displayDefault)
        #expect(settings.hudScreen == .active)
        settings.playerSource = .spotify
        settings.hudStyle = .notch
        settings.hudScreen = .pointer
        settings.mediaDuration = 3.2
        settings.showTrackChanges = true
        settings.replaceSystemHUD = true
        settings.volumeHUDEnabled = false
        settings.hudPosition = .top
        settings.hudDuration = 2.4
        settings.preferredDisplayUUID = "sample-display"
        let restored = AppSettings(defaults: defaults)
        #expect(restored.playerSource == .spotify)
        #expect(restored.hudStyle == .notch)
        #expect(restored.hudScreen == .pointer)
        #expect(restored.mediaDuration == 3.2)
        #expect(restored.showTrackChanges)
        #expect(restored.replaceSystemHUD)
        #expect(!restored.volumeHUDEnabled)
        #expect(restored.hudPosition == .top)
        #expect(restored.hudDuration == 2.4)
        #expect(restored.preferredDisplayUUID == "sample-display")
        settings.preferredDisplayUUID = nil
        #expect(AppSettings(defaults: defaults).preferredDisplayUUID == nil)
    }

    @Test func motionOverridesOnlyThePopupPolicyAndResetsToSystem() throws {
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(AppSettings(defaults: defaults).hudMotion == .system)
        defaults.set("unknown", forKey: "hudMotion")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.hudMotion == .system)
        for reduced in [false, true] {
            #expect(HUDMotion.system.isReduced(system: reduced) == reduced)
            #expect(!HUDMotion.animate.isReduced(system: reduced))
            #expect(HUDMotion.reduced.isReduced(system: reduced))
        }
        for policy in HUDMotion.allCases {
            settings.hudMotion = policy
            #expect(AppSettings(defaults: defaults).hudMotion == policy)
        }
        settings.resetAppearanceAndPlayer()
        #expect(AppSettings(defaults: defaults).hudMotion == .system)
    }

    @Test func savedPlacementSurvivesStyleChangesAndRestart() throws {
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("center", forKey: "hudPosition")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.hudPosition == .center)
        for position in HUDPosition.allCases {
            settings.hudPosition = position
            settings.hudStyle = .notch
            settings.hudStyle = .compact
            #expect(AppSettings(defaults: defaults).hudPosition == position)
        }
        settings.resetAppearanceAndPlayer()
        #expect(AppSettings(defaults: defaults).hudPosition == .bottom)
    }

    @Test func independentSourcesMigrateAndNeverStartSharedReplacementInDirectMode() throws {
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let initial = AppSettings(defaults: defaults)
        #expect(initial.volumeSource == .system && initial.brightnessSource == .system)
        defaults.set("Lunar", forKey: "externalSource")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.volumeSource == .lunar && settings.brightnessSource == .lunar)
        settings.replaceSystemHUD = true
        settings.volumeSource = .direct
        #expect(!settings.wantsGuard)
        settings.brightnessSource = .betterDisplay
        settings.resetAppearanceAndPlayer()
        let restored = AppSettings(defaults: defaults)
        #expect(restored.volumeSource == .direct && !restored.wantsGuard)
        let brightness = ExternalAdjustment(displayID: 2, level: .brightness(0.5))
        #expect(restored.accepts(brightness, from: .betterDisplay))
        #expect(!restored.accepts(brightness, from: .lunar))
        #expect(!restored.accepts(.init(displayID: 2, level: .mute(true)), from: .betterDisplay))
        restored.volumeSource = .system
        #expect(restored.wantsGuard)
    }

    @Test func automaticRevealRespectsPlaybackAndForegroundPreferences() throws {
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.showTrackChanges = true
        #expect(!settings.shouldReveal(.track, playerInFront: true))
        settings.showOnPause = false
        settings.showInPlayer = true
        let restored = AppSettings(defaults: defaults)
        #expect(!restored.shouldReveal(.pause, playerInFront: false))
        #expect(restored.shouldReveal(.play, playerInFront: true))
        restored.showTrackChanges = false
        #expect(!restored.shouldReveal(.play, playerInFront: true))
    }

    @Test func cameraDefaultNeverReplacesASavedStyle() throws {
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults, defaultStyle: .notch)
        #expect(settings.hudStyle == .notch)
        #expect(!settings.dockAtNotch)
        #expect(!settings.notchPercentage)
        settings.notchPercentage = true
        #expect(AppSettings(defaults: defaults).notchPercentage)
        settings.hudStyle = .classic
        #expect(AppSettings(defaults: defaults, defaultStyle: .notch).hudStyle == .classic)
        settings.dockAtNotch = true
        settings.resetAppearanceAndPlayer()
        #expect(settings.hudStyle == .notch && !settings.dockAtNotch && !settings.notchPercentage)
    }

    @Test func notchLayoutAndThicknessPersistAndResetWithoutChangingThePercentageDefault() throws {
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("unknown", forKey: "notchLayout")
        defaults.set(true, forKey: "notchPercentage")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.notchLayout == .below && settings.notchThickness == 5 && settings.notchPercentage)
        settings.notchLayout = .sides
        settings.notchThickness = 8
        let restored = AppSettings(defaults: defaults)
        #expect(restored.notchLayout == .sides && restored.notchThickness == 8 && restored.notchPercentage)
        settings.notchThickness = .nan
        #expect(settings.notchThickness == 5)
        settings.notchThickness = 50
        #expect(settings.notchThickness == 10)
        defaults.set(-1.0, forKey: "notchThickness")
        #expect(AppSettings(defaults: defaults).notchThickness == 2)
        settings.resetAppearanceAndPlayer()
        let reset = AppSettings(defaults: defaults)
        #expect(reset.notchLayout == .below && reset.notchThickness == 5 && !reset.notchPercentage)
    }

    @Test func invalidDurationsAreBoundedOnReadAndWrite() throws {
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(100.0, forKey: "hudDuration")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.hudDuration == 5)
        settings.hudDuration = -1
        #expect(settings.hudDuration == 0.5)
        #expect(defaults.double(forKey: "hudDuration") == 0.5)
        var appliedDuration: Double?
        settings.didChange = { appliedDuration = settings.hudDuration }
        settings.hudDuration = .nan
        #expect(settings.hudDuration == 1.3)
        #expect(defaults.double(forKey: "hudDuration") == 1.3)
        #expect(appliedDuration == 1.3)
        #expect(AppSettings(defaults: defaults).hudDuration == 1.3)
    }

    @Test func appearanceResetPreservesHardwarePolicyAndNotifiesOnce() throws {
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.replaceSystemHUD = true
        settings.keyboardEnabled = true
        settings.shortcuts[.keyboard]?.enabled = true
        settings.shortcuts[.keyboard]?.priority = true
        settings.followChosenApp = true
        settings.playerSource = .music
        settings.fitMediaWidth = true
        var notifications = 0
        settings.didChange = { notifications += 1 }
        settings.resetAppearanceAndPlayer()
        let saved = AppSettings(defaults: defaults)
        #expect(notifications == 1)
        #expect(saved.replaceSystemHUD && saved.keyboardEnabled)
        #expect(saved.shortcuts[.keyboard]?.enabled == true && saved.shortcuts[.keyboard]?.priority == true && !saved.followChosenApp)
        #expect(saved.shortcuts[.sound] == .standard(.sound))
        #expect(saved.playerSource == .off && !saved.fitMediaWidth)
        #expect(saved.hudDuration == 1.3 && saved.mediaDuration == 2)
    }

    @Test func soundChangesAreExplicitAndReadBack() {
        var value = true
        var writes = 0
        let sound = SystemSoundSettings(read: { value }, write: { requested in
            writes += 1
            value = requested
        })
        #expect(writes == 0)
        #expect(sound.feedbackEnabled)
        sound.refresh()
        #expect(writes == 0)
        sound.setFeedback(false)
        #expect(writes == 1)
        #expect(!sound.feedbackEnabled)
        let failed = SystemSoundSettings(read: { true }, write: { _ in throw CocoaError(.fileWriteUnknown) })
        failed.setFeedback(false)
        #expect(failed.feedbackEnabled)
        #expect(failed.errorMessage != nil)
    }
}
