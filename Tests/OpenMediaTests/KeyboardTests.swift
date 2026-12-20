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

    @Test func invalidOrFailedReadBlocksWrites() {
        let keyboard = KeyboardController(read: { .infinity }, write: { _ in Issue.record("Unexpected write") })
        keyboard.refresh()
        #expect(keyboard.value == nil)
        #expect(keyboard.error != nil)
        keyboard.set(0)
    }
}
