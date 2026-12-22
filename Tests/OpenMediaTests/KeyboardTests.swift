import Foundation
@testable import OpenMedia
import Testing

@MainActor
struct KeyboardTests {
    @Test func previewNeverReadsOrWritesAndHUDUsesReadback() {
        var reads = 0
        var writes = [Double]()
        var presented: Double?
        let keyboard = KeyboardController(read: { reads += 1; return 0.6 }, write: { writes.append($0) })
        keyboard.present = { value, _ in presented = value }
        keyboard.preview()
        keyboard.set(0.25)
        #expect(presented == 0.5)
        #expect(reads == 0 && writes.isEmpty)
        keyboard.refresh()
        keyboard.set(.nan)
        keyboard.set(2)
        #expect(writes == [1])
        #expect(reads == 2 && presented == 0.6)
    }

    @Test func shortcutStepStartsFromTheCurrentLevelAndStaysInRange() {
        var level = 0.97
        let keyboard = KeyboardController(read: { level }, write: { level = $0 })
        var shown = [Double]()
        keyboard.present = { value, _ in shown.append(value) }
        keyboard.step(1.0 / 16)
        level = 0.5
        keyboard.step(-1.0 / 16)
        #expect(shown == [1, 0.4375])
    }

    @Test func invalidOrFailedReadBlocksWrites() {
        let keyboard = KeyboardController(read: { .infinity }, write: { _ in Issue.record("Unexpected write") })
        keyboard.refresh()
        #expect(keyboard.value == nil)
        #expect(keyboard.error != nil)
        keyboard.set(0)
    }
}
