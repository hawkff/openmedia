import AppKit
@testable import OpenMedia
import SwiftUI
import Testing

@MainActor
struct AlertDesignTests {
    @Test func levelsAreNotReconstructedFromAlertTextOrMissingReadings() throws {
        let headset = Headset(id: "sample", name: "Earbuds", symbol: "airpodspro", levels: ["Left": 0, "Right": 255])
        let event = DeviceAlert.headphones(headset, connected: true, duration: .normal)
        #expect(event.levels == [BatteryReading(id: "Left", percent: 0)])
        #expect(event.announcement.contains("Left 0 percent"))
        #expect(!event.announcement.contains("Right"))
        #expect(DeviceAlert.headphones(headset, connected: false, duration: .short).levels.isEmpty)
        let low = try DeviceAlert.low(headset, reading: #require(event.levels.first), duration: .short)
        #expect(low.symbol == "airpodspro" && low.detail == "Left low")
    }

    @Test func colorBoundaryIsIndependentOfTheNotificationThreshold() {
        var settings = AlertPreferences()
        settings.batteryThreshold = 40
        var tracker = AlertTracker()
        settings.lowBattery = true
        _ = tracker.power(BatterySample(pluggedIn: false, percentage: 41), settings: settings)
        let result = tracker.power(BatterySample(pluggedIn: false, percentage: 40), settings: settings)
        #expect(result.first?.levels.first?.low == false)
        #expect(BatteryReading(id: "Left", percent: 19).low)
        #expect(!BatteryReading(id: "Left", percent: 20).low)
    }

    @Test func appearanceIsIndependentAndOldPreferencesStillLoad() throws {
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var original = AlertPreferences()
        original.charging = true
        original.batteryThreshold = 35
        try defaults.set(JSONEncoder().encode(original), forKey: "deviceAlerts")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.alertPreferences == original && settings.alertDesigns.headphones.gauge == .ring)
        settings.alertDesigns[.headphones].gauge = .fill
        settings.alertDesigns[.battery].compact = false
        let restored = AppSettings(defaults: defaults)
        #expect(restored.alertDesigns.headphones.gauge == .fill && restored.alertDesigns.headphones.compact)
        #expect(restored.alertDesigns.battery.gauge == .ring && !restored.alertDesigns.battery.compact)
        restored.resetAppearanceAndPlayer()
        #expect(restored.alertDesigns == AlertDesigns() && restored.alertPreferences == original)
    }

    @Test func samplesUseEveryLevelAndLowOnesStopAtTheThreshold() {
        var settings = AlertPreferences()
        settings.headphoneThreshold = 15
        var levels: [String: Double] = ["Left": 60, "Right": 7.4, "Case": 33, "Battery": 91, "Low": 40]
        let connected = AlertExample.connected.sample(levels: levels, source: .headphones, settings: settings)
        #expect(connected.levels.map(\.percent) == [60, 7, 33])
        let low = AlertExample.low.sample(levels: levels, source: .headphones, settings: settings)
        #expect(low.levels == [BatteryReading(id: "Left", percent: 15)])
        #expect(AlertExample.plugged.sample(levels: levels, source: .battery, settings: settings).levels.map(\.percent) == [91])
        #expect(AlertExample.low.sample(levels: levels, source: .battery, settings: settings).levels.map(\.percent) == [20])
        #expect(AlertExample.disconnected.sample(levels: levels, source: .headphones, settings: settings).levels.isEmpty)
        levels["Low"] = 3
        #expect(AlertExample.low.sample(levels: levels, source: .headphones, settings: settings).levels.map(\.percent) == [3])
        for source in AlertSource.allCases {
            let initial = AlertExample.low.sample(levels: AlertExample.levels, source: source, settings: AlertPreferences())
            #expect(initial.levels.first?.low == true)
        }
    }

    @Test func previewUsesRealViewWithoutEnablingAlertsOrReadingHardware() throws {
        _ = NSApplication.shared
        let settings = AlertPreferences()
        let hud = HUDPresenter(cameraHousing: { _ in nil })
        defer { hud.stop() }
        for source in AlertSource.allCases {
            let sample = AlertExample.low.sample(levels: AlertExample.levels, source: source, settings: settings)
            for gauge in BatteryGauge.allCases {
                hud.showAlert(sample, design: AlertDesign(gauge: gauge, compact: false))
                let panel = try #require(hud.panel)
                #expect(panel.ignoresMouseEvents && panel.isVisible)
                #expect(panel.frame.width == 340)
            }
        }
        #expect(!settings.headphones && !settings.battery)
    }
}
