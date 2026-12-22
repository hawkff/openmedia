import AppKit
@testable import OpenMedia
import SwiftUI
import Testing

@MainActor
struct LevelShortcutsTests {
    /// The pairs a MacBook Air (M2) keyboard driver reports.
    private let airKeys = "0x0007003a,0x00ff0005,0x0007003b,0x00ff0004,0x0007003c,0xff010010,0x0007003e,0x000c00cf,"
        + "0x00070043,0x000c00e2,0x00070044,0x000c00ea,0x00070045,0x000c00e9"

    private func settings() throws -> AppSettings {
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return AppSettings(defaults: defaults)
    }

    @Test func shortcutsNeedAModifierUnlessTheyAreFunctionKeys() {
        #expect(KeyShortcut(code: 0, flags: [], characters: "a") == nil)
        #expect(KeyShortcut(code: 0, flags: .shift, characters: "A") == nil)
        #expect(KeyShortcut(code: 96, flags: .function, characters: "\u{F708}")?.title == "F5")
        #expect(KeyShortcut(code: 126, flags: [.control, .function], characters: "\u{F700}")?.title == "⌃↑")
        let standard = LevelShortcuts.standard(.keyboard)
        #expect(KeyShortcut(code: 27, flags: [.command, .option], characters: "-") == standard.down)
        #expect(standard.up.title == "⌥⌘=" && standard.up.carbonFlags == 0x900)
    }

    @Test func defaultShortcutsNeverOverlap() {
        let all = LevelGroup.allCases.flatMap { group in group.keys.compactMap { LevelShortcuts.standard(group)[$0]?.title } }
        #expect(all.count == 7 && Set(all).count == 7)
    }

    @Test func savedKeyboardShortcutsFromEarlierBuildsStillLoad() throws {
        let json = #"{"enabled":true,"priority":true,"dim":{"flags":1572864,"key":"-","code":27},"brighten":{"flags":0,"key":"F6","code":97}}"#
        let saved = try JSONDecoder().decode(LevelShortcuts.self, from: Data(json.utf8))
        #expect(saved.enabled && saved.priority && saved.up.title == "F6" && saved.mute == nil)
        var restored = saved
        restored.restoreKeys(.keyboard)
        #expect(restored.enabled && restored.priority && restored.up.title == "⌥⌘=")
    }

    @Test func registersOnlyWhatIsOnAndCanWork() throws {
        let settings = try settings()
        #expect(settings.hotKeys(brightnessWorks: true, displayReady: true).isEmpty)
        for group in LevelGroup.allCases { settings.shortcuts[group]?.enabled = true }
        #expect(settings.hotKeys(brightnessWorks: true, displayReady: true).map(\.key) == LevelGroup.allCases.flatMap(\.keys))
        #expect(settings.hotKeys(brightnessWorks: false, displayReady: true).map(\.key) == LevelGroup.sound.keys)
        for group in LevelGroup.allCases { settings.shortcuts[group]?.enabled = false }
        settings.brightnessSource = .direct
        #expect(settings.hotKeys(brightnessWorks: true, displayReady: true) == HotKey.brightnessKeys)
        #expect(settings.hotKeys(brightnessWorks: false, displayReady: true).isEmpty)
        #expect(settings.hotKeys(brightnessWorks: true, displayReady: false).isEmpty)
        settings.controlBrightnessKeys = true
        #expect(settings.hotKeys(brightnessWorks: true, displayReady: false) == HotKey.controlKeys)
        #expect(settings.hotKeys(brightnessWorks: false, displayReady: true).isEmpty)
    }

    @Test func holdingRepeatsUntilReleaseAndMuteDoesNot() async throws {
        let hotKeys = LevelHotKeys()
        defer { hotKeys.stop() }
        var presses = [Bool]()
        hotKeys.press = { _, repeating in presses.append(repeating) }
        // Unusual keys, so the test never collides with a real shortcut.
        let flags: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
        let up = HotKey(key: .backlightUp, shortcut: KeyShortcut(105, flags, "F13"), exclusive: false)
        let mute = HotKey(key: .mute, shortcut: KeyShortcut(107, flags, "F14"), exclusive: false)
        hotKeys.select([up, mute])
        hotKeys.receive(0, down: true, delay: 0, interval: 0)
        // The release of another key arrives late.
        hotKeys.receive(1, down: false)
        for _ in 0 ..< 200 where presses.count < 3 { try await Task.sleep(for: .milliseconds(10)) }
        hotKeys.receive(0, down: false)
        let count = presses.count
        #expect(count >= 3 && presses.first == false && presses.dropFirst().allSatisfy { $0 })
        hotKeys.receive(1, down: true, delay: 0, interval: 0)
        try await Task.sleep(for: .milliseconds(300))
        #expect(presses.count == count + 1)
    }

    @Test func recordingReplacesAnUnfinishedRecordingAndEndsWithStop() {
        let hotKeys = LevelHotKeys()
        hotKeys.record(.dimmer) { _ in }
        hotKeys.record(.louder) { _ in }
        #expect(hotKeys.recording == .louder)
        hotKeys.stop()
        #expect(hotKeys.recording == nil)
    }

    @Test func macKeysComeFromTheKeyboardDriver() throws {
        let keys = try #require(MacKeys(map: airKeys, needsFn: false))
        #expect(keys[.dimmer] == "F1" && keys[.brighter] == "F2")
        #expect(keys[.mute] == "F10" && keys[.quieter] == "F11" && keys[.louder] == "F12")
        #expect(keys[.backlightUp] == nil && keys[.backlightDown] == nil)
        #expect(MacKeys(map: airKeys, needsFn: true)?[.louder] == "Fn-F12")
        #expect(MacKeys(map: "", needsFn: false) == nil && MacKeys(map: "0x0007003a", needsFn: false) == nil)
    }

    @Test func restoringKeepsRemapsOfOtherKeys() {
        func entry(_ from: UInt64, _ to: UInt64) -> [String: NSNumber] {
            ["HIDKeyboardModifierMappingSrc": NSNumber(value: from), "HIDKeyboardModifierMappingDst": NSNumber(value: to)]
        }
        let capsToEscape = entry(0x7_0000_0039, 0x7_0000_0029)
        let backlight = entry(0x7_0000_003E, 0xFF_0000_0009)
        let brightness = entry(0xFF01_0000_0020, 0x7_0000_003B)
        let volume = entry(0xC_0000_00E9, 0x7_0000_0045)
        let map = [capsToEscape, backlight, brightness, volume]
        #expect(KeyRemap.without(.keyboard, map) == [capsToEscape, brightness, volume])
        #expect(KeyRemap.without(.display, map) == [capsToEscape, backlight, volume])
        #expect(KeyRemap.without(.sound, map) == [capsToEscape, backlight, brightness])
    }

    @Test func sectionsRenderWithTheMacKeys() async throws {
        let settings = try settings()
        settings.shortcuts[.sound]?.enabled = true
        settings.shortcuts[.keyboard]?.enabled = true
        let keys = try #require(MacKeys(map: airKeys, needsFn: false))
        let form = Form {
            Section("Screen brightness keys") { ControlKeysToggle(settings: settings, keys: DirectKeys(), macKeys: keys) }
            ForEach(LevelGroup.allCases, id: \.self) { group in
                LevelShortcutsSection(group: group, settings: settings, hotKeys: LevelHotKeys(), macKeys: keys)
            }
        }.formStyle(.grouped)
        let view = NSHostingView(rootView: form)
        view.frame = NSRect(x: 0, y: 0, width: 553, height: 1420)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(400))
        try save(view, as: "level-keys")
    }

    private func save(_ view: NSView, as name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["OPENMEDIA_TEST_ARTIFACTS"] else { return }
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/\(name).png"))
    }

    @Test func keyboardBrightnessAppearsBesideTheCamera() async throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.main)
        let (top, width) = (screen.frame.maxY - 32, screen.frame.width / 2 - 89.5)
        let camera = try #require(CameraHousing(
            left: CGRect(x: screen.frame.minX, y: top, width: width, height: 32),
            right: CGRect(x: screen.frame.midX + 89.5, y: top, width: width, height: 32)
        ))
        let hud = HUDPresenter(cameraHousing: { _ in camera })
        defer { hud.stop() }
        (hud.style, hud.notchLayout, hud.notchThickness, hud.motion) = (.notch, .sides, 2, .animate)
        hud.duration = 5
        hud.showKeyboard(0.31, isPreview: false)
        let panel = try #require(hud.panel)
        #expect(panel.isVisible && panel.frame.width == 421 && panel.frame.maxY == screen.frame.maxY)
        let view = try #require(panel.contentView)
        func isLit() -> Bool {
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let row = bitmap.pixelsHigh / 2
            return (0 ..< bitmap.pixelsWide).contains { (bitmap.colorAt(x: $0, y: row)?.brightnessComponent ?? 0) > 0.6 }
        }
        // The meter fades in, which takes longer on a busy machine.
        for _ in 0 ..< 100 where !isLit() { try await Task.sleep(for: .milliseconds(20)) }
        #expect(isLit())
        try save(view, as: "keyboard-brightness-sides")
    }
}
