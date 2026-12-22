import AppKit
import Carbon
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

    init(_ code: Int, _ flags: NSEvent.ModifierFlags, _ key: String) {
        self.code = UInt32(code)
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
        self.init(Int(code), flags, name)
    }

    var title: String { modifiers.map(\.symbol).joined() + key }
    var carbonFlags: UInt32 { UInt32(modifiers.reduce(0) { $0 | $1.carbon }) }
}

/// The shortcuts for one level. Saved names predate Sound and Display.
struct LevelShortcuts: Codable, Equatable {
    enum CodingKeys: String, CodingKey {
        case enabled, priority, mute
        case down = "dim"
        case up = "brighten"
    }

    var enabled = false
    var priority = false
    var down: KeyShortcut
    var up: KeyShortcut
    var mute: KeyShortcut?

    static func standard(_ group: LevelGroup) -> Self {
        switch group {
        case .sound:
            let flags: NSEvent.ModifierFlags = [.control, .option, .command]
            return Self(
                down: KeyShortcut(kVK_DownArrow, flags, "↓"), up: KeyShortcut(kVK_UpArrow, flags, "↑"),
                mute: KeyShortcut(kVK_ANSI_M, flags, "M")
            )
        case .display:
            let flags: NSEvent.ModifierFlags = [.control, .option, .command]
            return Self(down: KeyShortcut(kVK_ANSI_Minus, flags, "-"), up: KeyShortcut(kVK_ANSI_Equal, flags, "="))
        case .keyboard:
            let flags: NSEvent.ModifierFlags = [.option, .command]
            return Self(down: KeyShortcut(kVK_ANSI_Minus, flags, "-"), up: KeyShortcut(kVK_ANSI_Equal, flags, "="))
        }
    }

    subscript(key: LevelKey) -> KeyShortcut? {
        get { key == .mute ? mute : key.raises ? up : down }
        set {
            guard let newValue else { return }
            if key == .mute { mute = newValue } else if key.raises { up = newValue } else { down = newValue }
        }
    }

    /// Resets the keys and keeps the switches.
    mutating func restoreKeys(_ group: LevelGroup) {
        let standard = Self.standard(group)
        (down, up, mute) = (standard.down, standard.up, standard.mute)
    }
}

struct HotKey: Equatable {
    let key: LevelKey
    let shortcut: KeyShortcut
    let exclusive: Bool
    /// A brightness key on the keyboard itself, not a shortcut from Settings.
    var hardware = false
    var fine = false

    /// Some keyboards send brightness as these ordinary keys, which a media key tap never sees.
    static let brightnessKeys: [HotKey] = [LevelKey.brighter, .dimmer].flatMap { key in
        let code = key == .brighter ? 144 : 145
        let whole = HotKey(key: key, shortcut: KeyShortcut(code, [], ""), exclusive: true, hardware: true)
        let fine = HotKey(key: key, shortcut: KeyShortcut(code, [.option, .shift], ""), exclusive: true, hardware: true, fine: true)
        return [whole, fine]
    }

    /// The same two keys held with Control, for the keyboard.
    static let controlKeys: [HotKey] = [(LevelKey.backlightUp, 144), (.backlightDown, 145)].map { key, code in
        HotKey(key: key, shortcut: KeyShortcut(code, .control, ""), exclusive: true, hardware: true)
    }
}

extension AppSettings {
    /// Every hot key to register now. Brightness needs a macOS version that OpenMedia can control.
    /// The Mac's own brightness keys stay with macOS until there is a display to change.
    func hotKeys(brightnessWorks: Bool, displayReady: Bool) -> [HotKey] {
        let custom = LevelGroup.allCases.flatMap { group -> [HotKey] in
            guard let saved = shortcuts[group], saved.enabled, brightnessWorks || group == .sound else { return [] }
            return group.keys.compactMap { key in saved[key].map { HotKey(key: key, shortcut: $0, exclusive: saved.priority) } }
        }
        guard brightnessWorks else { return custom }
        return custom + (displayReady && brightnessSource == .direct ? HotKey.brightnessKeys : [])
            + (controlBrightnessKeys ? HotKey.controlKeys : [])
    }
}

/// Registers system hot keys. These need no permission and never expose other typing.
@MainActor
final class LevelHotKeys: ObservableObject {
    @Published private(set) var refused = Set<LevelGroup>()
    @Published private(set) var recording: LevelKey?
    /// Called for the first press and for each repeat while the keys are held.
    var press: (HotKey, _ repeating: Bool) -> Void = { _, _ in }
    private var wanted = [HotKey]()
    private var current = [HotKey]()
    private var monitor: Any?
    private var registered: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private var repeating: Task<Void, Never>?
    private var held: Int?

    func select(_ keys: [HotKey]) {
        wanted = keys
        register(recording == nil ? keys : [])
    }

    /// Releases the hot keys while recording, because they never reach the window as key presses.
    func record(_ key: LevelKey, save: @escaping (KeyShortcut) -> Void) {
        stopRecording()
        recording = key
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

    func stop() {
        stopRecording()
        select([])
    }

    private func register(_ keys: [HotKey]) {
        guard keys != current else { return }
        unregister()
        current = keys
        guard !keys.isEmpty else { return }
        let kinds = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            var id = EventHotKeyID()
            let size = MemoryLayout<EventHotKeyID>.size
            guard let context, GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, size, nil, &id
            ) == noErr else { return OSStatus(eventNotHandledErr) }
            let keys = Unmanaged<LevelHotKeys>.fromOpaque(context).takeUnretainedValue()
            let (index, down) = (Int(id.id), GetEventKind(event) == UInt32(kEventHotKeyPressed))
            // Carbon delivers hot keys on the main thread.
            MainActor.assumeIsolated { keys.receive(index, down: down) }
            return noErr
        }, kinds.count, kinds, Unmanaged.passUnretained(self).toOpaque(), &handler)
        for (index, key) in keys.enumerated() {
            var reference: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x4F4D_4B42, id: UInt32(index))
            // An exclusive hot key keeps the same shortcut from reaching other apps while this one runs.
            let options = OptionBits(key.exclusive ? kEventHotKeyExclusive : kEventHotKeyNoOptions)
            RegisterEventHotKey(key.shortcut.code, key.shortcut.carbonFlags, id, GetEventDispatcherTarget(), options, &reference)
            if let reference { registered.append(reference) } else if !key.hardware { refused.insert(key.key.group) }
        }
    }

    private func unregister() {
        repeating?.cancel()
        held = nil
        registered.forEach { UnregisterEventHotKey($0) }
        registered = []
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        if !refused.isEmpty { refused = [] }
        current = []
    }

    func receive(_ index: Int, down: Bool, delay: Double = NSEvent.keyRepeatDelay, interval: Double = NSEvent.keyRepeatInterval) {
        // Releasing an earlier key must not stop the one held now.
        guard down || index == held else { return }
        repeating?.cancel()
        held = nil
        guard down, current.indices.contains(index) else { return }
        held = index
        let key = current[index]
        press(key, false)
        guard key.key != .mute else { return }
        repeating = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(max(0.15, delay)))
                // Enough for the whole range in fine steps, even if macOS never reports the release.
                for _ in 0 ..< 64 {
                    self?.press(key, true)
                    try await Task.sleep(for: .seconds(max(0.05, interval)))
                }
            } catch {}
        }
    }
}

struct LevelShortcutsSection: View {
    let group: LevelGroup
    @ObservedObject var settings: AppSettings
    @ObservedObject var hotKeys: LevelHotKeys
    var macKeys = MacKeys.builtIn
    @State private var result: String?

    private var shortcuts: Binding<LevelShortcuts> {
        Binding(get: { settings.shortcuts[group] ?? .standard(group) }, set: { settings.shortcuts[group] = $0 })
    }

    private var hasMacKeys: Bool { group.keys.contains { macKeys?[$0] != nil } }

    var body: some View {
        let enabled = shortcuts.wrappedValue.enabled
        Section("Shortcuts") {
            Toggle(isOn: shortcuts.enabled) {
                Text("Use my own shortcuts")
                if hasMacKeys {
                    Text("The Mac's own keys keep working.")
                } else if macKeys != nil {
                    Text("This Mac has no \(group.name) keys of its own.")
                }
            }
            .onChange(of: enabled) { on in
                if on, group == .keyboard { settings.keyboardEnabled = true }
            }
            ForEach(group.keys, id: \.self) { key in
                LabeledContent {
                    ShortcutButton(hotKeys: hotKeys, key: key, shortcut: shortcuts[key]).disabled(!enabled)
                } label: {
                    Text(key.title)
                    if let name = macKeys?[key] { Text("Mac key: \(name)") }
                }
            }
            Toggle(isOn: shortcuts.priority) {
                Text("Take priority over other apps")
                Text("If another app uses the same shortcut, only OpenMedia responds. Otherwise both do.")
            }
            .disabled(!enabled)
            if enabled {
                if hotKeys.refused.contains(group) {
                    Label("Something else already uses one of these shortcuts. Choose different keys.", systemImage: "exclamationmark.triangle")
                }
                if !settings.showsPopup(group) { Text("The pop-up is off. Turn it on in Pop-ups.").settingsNote() }
            }
            Button("Restore default keys", action: restore)
            Text(result ?? restoreNote).settingsNote()
        }
    }

    private var restoreNote: String {
        "Resets the shortcuts\(hasMacKeys ? " and undoes changes to the Mac's own \(group.name) keys" : ""). "
            + "Changes made in other apps, such as Karabiner-Elements, stay."
    }

    private func restore() {
        shortcuts.wrappedValue.restoreKeys(group)
        let changed = KeyRemap.restore(group)
        func list(_ name: (LevelKey) -> String?) -> String {
            group.keys.compactMap { key in name(key).map { "\(key.title) \($0)" } }.joined(separator: ", ")
        }
        var lines = ["Shortcuts: \(list { shortcuts.wrappedValue[$0]?.title })."]
        if hasMacKeys { lines.append("Mac keys: \(list { macKeys?[$0] }).") }
        switch changed {
        case true?: lines.append("Removed changes to the Mac's own keys.")
        case false?: if hasMacKeys { lines.append("The Mac's own keys had no changes.") }
        case nil: lines.append("macOS didn't allow changes to its own keys.")
        }
        result = lines.joined(separator: "\n")
    }
}

/// Control with the display brightness keys changes the keyboard instead.
struct ControlKeysToggle: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var keys: DirectKeys
    var macKeys = MacKeys.builtIn

    var body: some View {
        Toggle(isOn: $settings.controlBrightnessKeys) {
            Text("Use Control with the screen brightness keys")
            if let dimmer = macKeys?[.dimmer], let brighter = macKeys?[.brighter] {
                Text("⌃\(dimmer) is dimmer and ⌃\(brighter) is brighter. macOS uses them for external displays.")
            } else {
                Text("macOS uses these for external displays.")
            }
        }
        .onChange(of: settings.controlBrightnessKeys) { on in
            if on { settings.keyboardEnabled = true }
        }
        if settings.controlBrightnessKeys, keys.state != .active {
            Text("OpenMedia needs permission to handle these keys. Follow the steps in Key handling.").settingsNote()
        }
    }
}

private struct ShortcutButton: View {
    @ObservedObject var hotKeys: LevelHotKeys
    let key: LevelKey
    @Binding var shortcut: KeyShortcut?

    var body: some View {
        let recording = hotKeys.recording == key
        let title = shortcut?.title ?? "Choose"
        Button {
            if recording { hotKeys.stopRecording() } else { hotKeys.record(key) { shortcut = $0 } }
        } label: {
            Text(recording ? "Press keys…" : title).frame(minWidth: 72)
        }
        .accessibilityLabel(recording ? "Press the new \(key.title) shortcut" : "\(key.title) shortcut, \(title)")
        .help("Click, then press the new shortcut. Press Escape to cancel.")
        .onDisappear { hotKeys.stopRecording() }
    }
}
