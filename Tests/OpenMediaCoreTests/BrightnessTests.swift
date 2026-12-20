import OpenMediaCore
import Testing

struct BrightnessTests {
    @Test(arguments: [Double.nan, .infinity, -.infinity, -0.01, 1.01, .greatestFiniteMagnitude])
    func invalidReadingsHaveNoPercentage(_ value: Double) {
        #expect(BrightnessSnapshot(target: BrightnessSnapshot.preview.target, value: value).percentage == nil)
    }

    @Test func validReadingsAndIdentity() {
        #expect(BrightnessSnapshot(target: BrightnessSnapshot.preview.target, value: 0).percentage == 0)
        #expect(BrightnessSnapshot.preview.percentage == 50)
        #expect(BrightnessSnapshot(target: BrightnessSnapshot.preview.target, value: 1).percentage == 100)
        #expect(DisplayIdentity(displayID: 7, uuid: "one") != DisplayIdentity(displayID: 7, uuid: "two"))
    }
}
