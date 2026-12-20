@testable import OpenMedia
import Testing

struct DeviceAlertTests {
    @Test func batteryBaselineEdgesAndRecovery() {
        var tracker = AlertTracker()
        var settings = AlertPreferences()
        #expect(!settings.battery && !settings.headphones)
        settings.lowBattery = true
        settings.charging = true
        func sample(_ percent: Int, plugged: Bool = false) -> [DeviceAlert] {
            tracker.power(BatterySample(pluggedIn: plugged, percentage: percent), settings: settings)
        }
        #expect(sample(50, plugged: true).isEmpty)
        #expect(sample(50).first?.title == "On battery")
        #expect(sample(20).first?.title == "Low battery")
        #expect(sample(18).isEmpty)
        #expect(sample(19, plugged: true).count == 1)
        #expect(sample(24, plugged: true).isEmpty)
        #expect(sample(21).count == 1)
        #expect(sample(20).count == 1)
    }

    @Test func headphonesAlertPerComponentAndIgnoreUnknownLevels() {
        var tracker = AlertTracker()
        var settings = AlertPreferences()
        settings.lowHeadphones = true
        settings.connections = true
        let device = Headset(id: "test", name: "Earbuds", symbol: "headphones", levels: ["Left": 25, "Right": 40, "Case": 60])
        #expect(tracker.headphones([], settings: settings).isEmpty)
        let connected = tracker.headphones([device], settings: settings).first
        #expect(connected?.levels.map(\.id) == ["Left", "Right", "Case"])
        #expect(connected?.announcement.contains("Left 25 percent") == true)
        var sample = device
        sample.levels = ["Left": 20, "Right": 255]
        #expect(tracker.headphones([sample], settings: settings).count == 1)
        sample.levels = ["Left": 0, "Right": 0, "Case": 19]
        #expect(tracker.headphones([sample], settings: settings).count == 2)
        #expect(tracker.headphones([sample], settings: settings).isEmpty)
        #expect(tracker.headphones([device], settings: settings).isEmpty)
        #expect(tracker.headphones([sample], settings: settings).count == 3)
        #expect(tracker.headphones([], settings: settings).first?.detail == "Disconnected")
        #expect(tracker.headphones([], settings: settings).isEmpty)
    }
}
