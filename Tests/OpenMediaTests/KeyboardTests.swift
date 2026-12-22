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

    @Test func shortcutsNeedAModifierUnlessTheyAreFunctionKeys() {
        #expect(KeyShortcut(code: 0, flags: [], characters: "a") == nil)
        #expect(KeyShortcut(code: 0, flags: .shift, characters: "A") == nil)
        #expect(KeyShortcut(code: 96, flags: .function, characters: "\u{F708}")?.title == "F5")
        #expect(KeyShortcut(code: 126, flags: [.control, .function], characters: "\u{F700}")?.title == "⌃↑")
        #expect(KeyShortcut(code: 27, flags: [.command, .option], characters: "-") == KeyboardKeys().dim)
        #expect(KeyboardKeys().brighten.title == "⌥⌘=" && KeyboardKeys().brighten.carbonFlags == 0x900)
    }

    @Test func recordingReplacesAnUnfinishedRecordingAndEndsWithStop() {
        let shortcuts = KeyboardShortcuts()
        shortcuts.record("Dimmer") { _ in }
        shortcuts.record("Brighter") { _ in }
        #expect(shortcuts.recording == "Brighter")
        shortcuts.stop()
        #expect(shortcuts.recording == nil)
    }

    @Test func restoringKeepsRemapsThatDoNotInvolveBrightness() {
        func entry(_ from: UInt64, _ to: UInt64) -> [String: NSNumber] {
            ["HIDKeyboardModifierMappingSrc": NSNumber(value: from), "HIDKeyboardModifierMappingDst": NSNumber(value: to)]
        }
        let capsToEscape = entry(0x7_0000_0039, 0x7_0000_0029)
        let map = [entry(0x7_0000_003E, 0xFF_0000_0009), capsToEscape, entry(0xC_0000_006F, 0x7_0000_003B)]
        #expect(KeyRemap.withoutBrightness(map) == [capsToEscape])
    }

    @Test func invalidOrFailedReadBlocksWrites() {
        let keyboard = KeyboardController(read: { .infinity }, write: { _ in Issue.record("Unexpected write") })
        keyboard.refresh()
        #expect(keyboard.value == nil)
        #expect(keyboard.error != nil)
        keyboard.set(0)
    }
}
