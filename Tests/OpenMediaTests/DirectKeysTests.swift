import AppKit
@testable import OpenMedia
import Testing

@MainActor
struct DirectKeysTests {
    @Test func menuLinkNamesMissingAccessAndStaysQuietWhileListening() {
        #expect(DirectKeys.State.active.attention == nil)
        #expect(DirectKeys.State.permission.attention == "Allow Key Handling…")
        #expect(DirectKeys.State.unavailable.attention == "Check Key Handling…")
        #expect(DirectKeys.State.off.attention == "Check Key Handling…")
    }

    @Test func permissionPageFollowsTheMacOSVersion() {
        func access(_ major: Int, _ minor: Int) -> KeyAccess {
            KeyAccess(OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 1))
        }
        #expect(access(26, 7).page == "Accessibility" && !access(26, 7).addedByHand)
        #expect(access(27, 2).page == "Device Control and Data Access" && !access(27, 2).addedByHand)
        #expect(access(27, 3).page == "System & App Protection Override" && access(27, 3).addedByHand)
        #expect(access(28, 0).addedByHand)
    }

    @Test func remembersThatThePermissionWorkedBefore() throws {
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(!DirectKeys(defaults: defaults).wasAllowed)
        let keys = DirectKeys(defaults: defaults)
        keys.setEnabled(true)
        let worked = keys.state == .active
        keys.stop()
        #expect(DirectKeys(defaults: defaults).wasAllowed == worked)
    }

    @Test func onlySupportedMediaButtonsAndMatchingReleasesAreConsumed() {
        var filter = LevelKeyFilter()
        var steps = [Double]()
        func handle(_ data: Int, subtype: Int = 8, flags: NSEvent.ModifierFlags = []) -> Bool {
            filter.handle(subtype: subtype, data: data, modifiers: flags, resolve: { key in
                guard key.group == .sound else { return nil }
                return { steps.append($0) }
            }, enqueue: { $0($1) })
        }
        #expect(!handle(0x0000_0A00, subtype: 0))
        #expect(!handle(0x0000_0A00, flags: .option))
        #expect(!handle(0x0000_0A01))
        #expect(!handle(0x0000_0B00))
        #expect(!handle(0x0002_0A00))
        #expect(!handle(0x0010_0A00))
        #expect(!handle(0x0000_0A00, flags: .command))
        #expect(handle(0x0000_0A00))
        #expect(handle(0x0000_0A01, flags: [.option, .shift]))
        #expect(handle(0x0000_0B00))
        #expect(!handle(0x0000_0B00))
        #expect(handle(0x0001_0A00))
        #expect(handle(0x0001_0B00))
        #expect(steps == [0.0625, 0.015625, -0.0625])
    }

    @Test func appKitSystemEventRoundTripsThroughCoreGraphicsWithoutPosting() throws {
        let button = try #require(NSEvent.otherEvent(
            with: .systemDefined, location: .zero, modifierFlags: [.shift, .option], timestamp: 0,
            windowNumber: 0, context: nil, subtype: 8, data1: 0x0003_0A00, data2: -1
        )?.cgEvent)
        var filter = LevelKeyFilter()
        var delta = 0.0
        let consumed = filter.handle(button, resolve: { key in
            guard key == .dimmer else { return nil }
            return { delta = $0 }
        }, enqueue: { $0($1) })
        #expect(consumed && delta == -0.015625)
    }

    @Test func controlTurnsBrightnessKeysIntoKeyboardKeysOnlyWhenWanted() {
        for wanted in [true, false] {
            var filter = LevelKeyFilter()
            var pressed = [LevelKey]()
            func handle(_ data: Int, _ flags: NSEvent.ModifierFlags) -> Bool {
                filter.handle(subtype: 8, data: data, modifiers: flags, resolve: { key in
                    guard key.group == .keyboard, wanted else { return nil }
                    return { step in pressed.append(step > 0 ? .backlightUp : .backlightDown) }
                }, enqueue: { $0($1) })
            }
            #expect(handle(0x0003_0A00, .control) == wanted)
            #expect(handle(0x0003_0A01, .control) == wanted)
            #expect(handle(0x0003_0B00, .control) == wanted)
            #expect(handle(0x0002_0A00, .control) == wanted)
            // Letting go of Control during the hold pauses it. A dedicated key is never taken.
            #expect(handle(0x0002_0A01, []) == wanted)
            #expect(!handle(0x0015_0A00, []) && !handle(0x0016_0A00, []))
            #expect(!handle(0x0000_0A00, .control) && !handle(0x0002_0A00, [.control, .command]))
            #expect(pressed == (wanted ? [.backlightDown, .backlightDown, .backlightUp] : []))
        }
    }

    @Test func muteRepeatNeverTogglesTwice() {
        var filter = LevelKeyFilter()
        var toggles = 0
        for data in [0x0007_0A00, 0x0007_0A01, 0x0007_0B00] {
            let handled = filter.handle(subtype: 8, data: data, modifiers: [], resolve: { _ in
                { _ in toggles += 1 }
            }, enqueue: { $0($1) })
            #expect(handled)
        }
        #expect(toggles == 1)
    }
}
