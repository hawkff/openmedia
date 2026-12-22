import AppKit
import Carbon
import IOKit.hid
import SwiftUI

struct KeyShortcut: Codable, Equatable {
    let code: UInt32
    let flags: UInt
    let key: String

    private struct Modifier {
        let flag: NSEvent.ModifierFlags
        let symbol: String
        let carbon: Int
    }

    private var modifiers: [Modifier] {
        let control = Modifier(flag: .control, symbol: "⌃", carbon: controlKey)
        let option = Modifier(flag: .option, symbol: "⌥", carbon: optionKey)
        let shift = Modifier(flag: .shift, symbol: "⇧", carbon: shiftKey)
        let command = Modifier(flag: .command, symbol: "⌘", carbon: cmdKey)
        return [control, option, shift, command].filter { NSEvent.ModifierFlags(rawValue: flags).contains($0.flag) }
    }

    init(code: UInt32, flags: NSEvent.ModifierFlags, key: String) {
        self.code = code
        self.flags = flags.intersection([.control, .option, .shift, .command]).rawValue
        self.key = key
    }

    /// Accepts function keys alone. Any other key needs Control, Option or Command, so typing never triggers it.
    init?(code: UInt16, flags: NSEvent.ModifierFlags, characters: String?) {
        guard let scalar = characters?.unicodeScalars.first else { return nil }
        let name: String
        switch Int(scalar.value) {
        case NSF1FunctionKey ... NSF20FunctionKey: name = "F\(Int(scalar.value) - NSF1FunctionKey + 1)"
        case _ where flags.isDisjoint(with: [.control, .option, .command]): return nil
        case NSUpArrowFunctionKey: name = "↑"
        case NSDownArrowFunctionKey: name = "↓"
        case NSLeftArrowFunctionKey: name = "←"
        case NSRightArrowFunctionKey: name = "→"
        case 0x21 ..< 0xF700 where scalar.value != 0x7F: name = String(scalar).uppercased()
        default: name = "Key \(code)"
        }
        self.init(code: UInt32(code), flags: flags, key: name)
    }

    var title: String { modifiers.map(\.symbol).joined() + key }
    var carbonFlags: UInt32 { UInt32(modifiers.reduce(0) { $0 | $1.carbon }) }
}

struct KeyboardKeys: Codable, Equatable {
    var enabled = false
    var priority = false
    var dim = KeyShortcut(code: UInt32(kVK_ANSI_Minus), flags: [.option, .command], key: "-")
    var brighten = KeyShortcut(code: UInt32(kVK_ANSI_Equal), flags: [.option, .command], key: "=")
}

/// Registers system hot keys. These need no permission and never expose other typing.
@MainActor
final class KeyboardShortcuts: ObservableObject {
    @Published private(set) var refused = false
    @Published private(set) var recording: String?
    var press: (Double) -> Void = { _ in }
    private var wanted = KeyboardKeys()
    private var current = KeyboardKeys()
    private var monitor: Any?
    private var registered: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?

    func select(_ keys: KeyboardKeys) {
        wanted = keys
        register(recording == nil ? keys : KeyboardKeys())
    }

    /// Releases the hot keys while recording, because they never reach the window as key presses.
    func record(_ name: String, save: @escaping (KeyShortcut) -> Void) {
        stopRecording()
        recording = name
        select(wanted)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == UInt16(kVK_Escape) {
                self?.stopRecording()
            } else if let next = KeyShortcut(
                code: event.keyCode, flags: event.modifierFlags, characters: event.charactersIgnoringModifiers
            ) {
                save(next)
                self?.stopRecording()
            }
            return nil
        }
    }

    func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard recording != nil else { return }
        recording = nil
        select(wanted)
    }

    // shortcut: holding the keys changes one step, add a repeat timer if people expect a ramp.
    private func register(_ keys: KeyboardKeys) {
        guard keys != current else { return }
        unregister()
        current = keys
        guard keys.enabled else { return }
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            var id = EventHotKeyID()
            let size = MemoryLayout<EventHotKeyID>.size
            guard let context, GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, size, nil, &id
            ) == noErr else { return OSStatus(eventNotHandledErr) }
            let shortcuts = Unmanaged<KeyboardShortcuts>.fromOpaque(context).takeUnretainedValue()
            let step = id.id == 1 ? -1.0 / 16 : 1.0 / 16
            // Carbon delivers hot keys on the main thread.
            MainActor.assumeIsolated { shortcuts.press(step) }
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
        // An exclusive hot key keeps the same shortcut from reaching other apps while this one runs.
        let options = OptionBits(keys.priority ? kEventHotKeyExclusive : kEventHotKeyNoOptions)
        for (index, shortcut) in [keys.dim, keys.brighten].enumerated() {
            var key: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x4F4D_4B42, id: UInt32(index + 1))
            RegisterEventHotKey(shortcut.code, shortcut.carbonFlags, id, GetEventDispatcherTarget(), options, &key)
            if let key { registered.append(key) }
        }
        refused = installed != noErr || registered.count != 2
    }

    func stop() {
        stopRecording()
        unregister()
    }

    private func unregister() {
        registered.forEach { UnregisterEventHotKey($0) }
        registered = []
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        refused = false
        current = KeyboardKeys()
    }
}

/// Key changes made with hidutil or a similar tool.
enum KeyRemap {
    /// Display and keyboard brightness usages by page: Apple top case, Apple keyboard and consumer control.
    private static let brightness: Set<UInt64> = {
        let pages: [UInt64: [UInt64]] = [0xFF: [4, 5, 7, 8, 9], 0xFF01: [0x20, 0x21], 0x0C: [0x6F, 0x70, 0x79, 0x7A, 0x7C]]
        return Set(pages.flatMap { page, usages in usages.map { page << 32 | $0 } })
    }()

    static func withoutBrightness(_ map: [[String: NSNumber]]) -> [[String: NSNumber]] {
        map.filter { brightness.isDisjoint(with: $0.values.map(\.uint64Value)) }
    }

    /// Removes brightness remaps from every keyboard and keeps the rest. Returns nil if macOS refuses the change.
    static func restore() -> Bool? {
        let property = "UserKeyMapping" as CFString
        let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        guard let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else { return nil }
        var changed = false
        for service in services {
            guard let map = IOHIDServiceClientCopyProperty(service, property) as? [[String: NSNumber]] else { continue }
            let kept = withoutBrightness(map)
            guard kept.count != map.count else { continue }
            guard IOHIDServiceClientSetProperty(service, property, kept as CFArray) else { return nil }
            changed = true
        }
        return changed
    }
}

struct KeyboardKeysSection: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var shortcuts: KeyboardShortcuts
    @State private var result: String?

    var body: some View {
        Section("Keyboard brightness") {
            Toggle("Change keyboard brightness with shortcuts", isOn: Binding(
                get: { settings.keyboardKeys.enabled },
                set: { enabled in
                    settings.keyboardKeys.enabled = enabled
                    if enabled { settings.keyboardEnabled = true }
                }
            ))
            if settings.keyboardKeys.enabled {
                LabeledContent("Dimmer") { ShortcutButton(shortcuts: shortcuts, label: "Dimmer", shortcut: $settings.keyboardKeys.dim) }
                LabeledContent("Brighter") { ShortcutButton(shortcuts: shortcuts, label: "Brighter", shortcut: $settings.keyboardKeys.brighten) }
                Toggle(isOn: $settings.keyboardKeys.priority) {
                    Text("Take priority over other apps")
                    Text("If another app uses the same shortcut, only OpenMedia responds. Otherwise both do.")
                }
                if shortcuts.refused { Text("macOS refused a shortcut. Choose a different one.").settingsNote() }
                if !settings.keyboardEnabled { Text("The pop-up is off. Turn it on in Pop-ups.").settingsNote() }
            }
            Button("Restore Mac defaults") {
                settings.keyboardKeys = KeyboardKeys()
                switch KeyRemap.restore() {
                case true?: result = "Removed the changed brightness keys. OpenMedia shortcuts are off."
                case false?: result = "The Mac's brightness keys were not changed. OpenMedia shortcuts are off."
                case nil: result = "macOS did not allow the change. OpenMedia shortcuts are off."
                }
            }
            Text(result ?? "Turns these shortcuts off and removes remaps of the brightness keys. Shortcuts in other apps stay.")
                .settingsNote()
        }
    }
}

private struct ShortcutButton: View {
    @ObservedObject var shortcuts: KeyboardShortcuts
    let label: String
    @Binding var shortcut: KeyShortcut

    var body: some View {
        let recording = shortcuts.recording == label
        Button(recording ? "Press keys…" : shortcut.title) {
            if recording { shortcuts.stopRecording() } else { shortcuts.record(label) { shortcut = $0 } }
        }
        .accessibilityLabel("\(label) shortcut, \(shortcut.title)")
        .help("Click, then press the new shortcut. Press Escape to cancel.")
        .onDisappear { shortcuts.stopRecording() }
    }
}
