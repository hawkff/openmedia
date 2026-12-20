import Foundation
@testable import OpenMedia
import Testing

struct ExternalFeedbackTests {
    @Test func betterDisplayNormalizesKnownControlsOnly() {
        let json = #"{"displayID":9,"controlTarget":"hardwareBrightness","value":35,"maxValue":70}"#
        #expect(ExternalAdjustment.betterDisplay(json) == .init(displayID: 9, level: .brightness(0.5)))
        #expect(ExternalAdjustment.betterDisplay(#"{"systemIconID":4}"#)?.level == .mute(true))
        #expect(ExternalAdjustment.betterDisplay(#"{"controlTarget":"text","value":1,"maxValue":2}"#) == nil)
        #expect(ExternalAdjustment.betterDisplay(#"{"controlTarget":"volume","value":1,"maxValue":0}"#) == nil)
        #expect(ExternalAdjustment.betterDisplay(String(repeating: "x", count: 4097)) == nil)
    }

    @Test func settingsOfferInstalledAppsAndKeepTheSavedChoice() {
        #expect(InputSource.choices(keeping: .system) { _ in false } == [.system, .direct])
        #expect(InputSource.choices(keeping: .lunar) { _ in false } == [.system, .direct, .lunar])
        let withBetterDisplay = InputSource.choices(keeping: .direct) { $0 == "pro.betterdisplay.BetterDisplay" }
        #expect(withBetterDisplay == [.system, .direct, .betterDisplay])
        // The saved value keeps its old name so existing choices still load.
        #expect(InputSource.direct.title == "OpenMedia" && InputSource(rawValue: "OpenMedia Direct") == .direct)
    }

    @Test func lunarPreservesExtendedBrightnessButRejectsAmbiguousLines() {
        #expect(ExternalAdjustment.lunar(Data(#"{"display":7,"brightness":-0.2}"#.utf8)) == .init(displayID: 7, level: .brightness(-0.2)))
        #expect(ExternalAdjustment.lunar(Data(#"{"display":7,"volume":0.2,"mute":true}"#.utf8)) == nil)
        #expect(ExternalAdjustment.lunar(Data(#"{"display":7,"volume":3}"#.utf8)) == nil)
    }
}
