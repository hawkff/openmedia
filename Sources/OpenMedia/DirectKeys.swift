import AppKit
@preconcurrency import ApplicationServices

/// NX_SUBTYPE_AUX_CONTROL_BUTTON sends a key number and a down/up byte in data1.
enum LevelKey: Int {
    case louder = 0, quieter = 1, brighter = 2, dimmer = 3, mute = 7, backlightUp = 21, backlightDown = 22

    /// The key that Control turns this one into.
    var withControl: LevelKey? {
        switch self {
        case .brighter: .backlightUp
        case .dimmer: .backlightDown
        default: nil
        }
    }

    var raises: Bool { self == .louder || self == .brighter || self == .backlightUp }

    func step(fine: Bool) -> Double {
        let amount = fine ? 1.0 / 64 : 1.0 / 16
        return raises || self == .mute ? amount : -amount
    }
}

@MainActor
struct LevelKeyFilter {
    typealias Action = @MainActor (Double) -> Void
    private struct Press {
        let target: LevelKey
        let action: Action
    }

    private var held: [LevelKey: Press] = [:]

    mutating func handle(
        _ event: CGEvent, resolve: (LevelKey) -> Action?, enqueue: (@escaping Action, Double) -> Void
    ) -> Bool {
        guard event.type.rawValue == NSEvent.EventType.systemDefined.rawValue,
              let key = NSEvent(cgEvent: event), key.type == .systemDefined else { return false }
        return handle(subtype: Int(key.subtype.rawValue), data: key.data1, modifiers: key.modifierFlags, resolve: resolve, enqueue: enqueue)
    }

    mutating func handle(
        subtype: Int, data: Int, modifiers: NSEvent.ModifierFlags,
        resolve: (LevelKey) -> Action?, enqueue: (@escaping Action, Double) -> Void
    ) -> Bool {
        guard subtype == 8, let key = LevelKey(rawValue: (data >> 16) & 0xFFFF) else { return false }
        let phase = (data >> 8) & 0xFF
        if phase == 0x0B { return held.removeValue(forKey: key) != nil }
        guard phase == 0x0A else { return false }
        let repeating = data & 1 != 0
        let flags = modifiers.intersection([.command, .control, .option, .shift])
        let fine = flags == [.option, .shift]
        // Dedicated keyboard brightness keys stay with macOS.
        let plain = (flags.isEmpty || fine) && key.group != .keyboard
        let target = plain ? key : flags == .control ? key.withControl : nil
        if !repeating {
            held[key] = target.flatMap { target in resolve(target).map { Press(target: target, action: $0) } }
        }
        guard let press = held[key] else { return false }
        // Changing Control during a hold must not keep adjusting the first target.
        if !repeating || key != .mute, press.target == target {
            enqueue(press.action, key.step(fine: fine))
        }
        return true
    }
}

@MainActor
final class DirectKeys: ObservableObject {
    enum State: String {
        case off = "Off"
        case permission = "Needs permission"
        case active = "Listening"
        case unavailable = "Unavailable"

        /// The menu link shown while OpenMedia should handle keys but can't. It names the cause when that is known.
        var attention: String? {
            switch self {
            case .active: nil
            case .permission: "Allow Key Handling…"
            case .off, .unavailable: "Check Key Handling…"
            }
        }
    }

    @Published private(set) var state = State.off {
        didSet {
            if state != oldValue { AppDiagnostic.record("OpenMedia key handling: \(state.rawValue)") }
            if state == .active, !wasAllowed { defaults.set(true, forKey: Self.allowedKey) }
        }
    }

    private static let allowedKey = "keyHandlingAllowed"
    private let defaults: UserDefaults
    /// macOS drops the permission after an update, and the old entry has to go before a new one works.
    var wasAllowed: Bool { defaults.bool(forKey: Self.allowedKey) }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var resolve: (LevelKey) -> LevelKeyFilter.Action? = { _ in nil }
    private var filter = LevelKeyFilter()
    private var port: CFMachPort?
    private var monitor: Task<Void, Never>?
    private var generation = 0

    func setEnabled(_ enabled: Bool) {
        guard enabled else { stop(); return }
        guard monitor == nil else { return }
        refresh()
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard let self else { return }
                if state != .unavailable { refresh() }
            }
        }
    }

    func requestAccess() {
        guard state == .permission else { return }
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        refresh()
    }

    func retry() {
        if state == .unavailable { refresh() }
    }

    private func refresh() {
        guard AXIsProcessTrusted() else {
            if state != .permission { disconnect(.permission) }
            return
        }
        if let port, CGEvent.tapIsEnabled(tap: port) { return }
        if port != nil { disconnect(.unavailable) }
        // Subscribe only to system-defined events, never ordinary keyboard input.
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: 1 << NSEvent.EventType.systemDefined.rawValue,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let keys = Unmanaged<DirectKeys>.fromOpaque(context).takeUnretainedValue()
                // The only run-loop source for this port is installed on the main thread.
                let handled = MainActor.assumeIsolated { keys.receive(type, event: event) }
                return handled ? nil : Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            state = .unavailable
            return
        }
        port = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        if CGEvent.tapIsEnabled(tap: tap) {
            state = .active
        } else {
            disconnect(.unavailable)
        }
    }

    private func receive(_ type: CGEventType, event: CGEvent) -> Bool {
        guard state == .active else { return false }
        if type == .tapDisabledByTimeout, let port {
            generation += 1
            filter = LevelKeyFilter()
            CGEvent.tapEnable(tap: port, enable: true)
            return false
        }
        if type == .tapDisabledByUserInput {
            disconnect(.unavailable)
            return false
        }
        let current = generation
        return filter.handle(event, resolve: resolve) { action, step in
            // Hardware calls and window layout must never block the event callback.
            DispatchQueue.main.async { [weak self] in
                guard let self, generation == current, state == .active else { return }
                action(step)
            }
        }
    }

    private func disconnect(_ next: State) {
        generation += 1
        filter = LevelKeyFilter()
        if let port { CFMachPortInvalidate(port) }
        port = nil
        state = next
    }

    func stop() {
        monitor?.cancel()
        monitor = nil
        if state != .off { disconnect(.off) }
    }
}
