import Foundation
import IOKit
import IOKit.hid

enum LevelGroup: String, CaseIterable {
    case sound, display, keyboard

    var keys: [LevelKey] {
        switch self {
        case .sound: [.louder, .quieter, .mute]
        case .display: [.brighter, .dimmer]
        case .keyboard: [.backlightUp, .backlightDown]
        }
    }

    var name: String {
        switch self {
        case .sound: "volume"
        case .display: "brightness"
        case .keyboard: "keyboard brightness"
        }
    }
}

extension LevelKey {
    var group: LevelGroup {
        switch self {
        case .louder, .quieter, .mute: .sound
        case .brighter, .dimmer: .display
        case .backlightUp, .backlightDown: .keyboard
        }
    }

    var title: String {
        switch self {
        case .louder: "Louder"
        case .quieter: "Quieter"
        case .mute: "Mute"
        case .brighter, .backlightUp: "Brighter"
        case .dimmer, .backlightDown: "Dimmer"
        }
    }

    /// HID usage page and usage for this key on Apple and standard keyboards.
    var usages: Set<UInt32> {
        switch self {
        case .louder: [0x000C_00E9]
        case .quieter: [0x000C_00EA]
        case .mute: [0x000C_00E2]
        case .brighter: [0x00FF_0004, 0xFF01_0020, 0x000C_006F]
        case .dimmer: [0x00FF_0005, 0xFF01_0021, 0x000C_0070]
        case .backlightUp: [0x00FF_0008, 0x000C_0079]
        case .backlightDown: [0x00FF_0009, 0x000C_007A]
        }
    }
}

/// The function keys printed on this Mac's own keyboard, as its driver reports them.
struct MacKeys {
    static let builtIn = MacKeys.read()
    private let names: [LevelKey: String]

    /// The driver lists pairs of a function key and the control it sends.
    init?(map: String, needsFn: Bool) {
        let values = map.split(separator: ",").compactMap { UInt32($0.trimmingCharacters(in: .whitespaces).dropFirst(2), radix: 16) }
        guard values.count > 1, values.count.isMultiple(of: 2) else { return nil }
        var names = [LevelKey: String]()
        for pair in stride(from: 0, to: values.count, by: 2) where (0x0007_003A ... 0x0007_0045).contains(values[pair]) {
            for key in LevelGroup.allCases.flatMap(\.keys) where key.usages.contains(values[pair + 1]) {
                names[key] = (needsFn ? "Fn-F" : "F") + "\(values[pair] - 0x0007_0039)"
            }
        }
        self.names = names
    }

    subscript(key: LevelKey) -> String? { names[key] }

    private static func read() -> MacKeys? {
        var services: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDEventDriver"), &services) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(services) }
        func property(_ name: String, of service: io_object_t) -> Any? {
            IORegistryEntryCreateCFProperty(service, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        while case let service = IOIteratorNext(services), service != 0 {
            defer { IOObjectRelease(service) }
            if property("Built-In", of: service) as? Bool == true, let map = property("FnFunctionUsageMap", of: service) as? String {
                return MacKeys(map: map, needsFn: UserDefaults.standard.bool(forKey: "com.apple.keyboard.fnState"))
            }
        }
        return nil
    }
}

/// Key changes made with hidutil or a similar tool.
enum KeyRemap {
    static func without(_ group: LevelGroup, _ map: [[String: NSNumber]]) -> [[String: NSNumber]] {
        let usages = Set(group.keys.flatMap(\.usages).map { UInt64($0 >> 16) << 32 | UInt64($0 & 0xFFFF) })
        return map.filter { usages.isDisjoint(with: $0.values.map(\.uint64Value)) }
    }

    /// Removes remaps of these keys from every keyboard and keeps the rest. Returns nil if macOS refuses the change.
    static func restore(_ group: LevelGroup) -> Bool? {
        let property = "UserKeyMapping" as CFString
        let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        guard let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else { return nil }
        var changed = false
        for service in services {
            guard let map = IOHIDServiceClientCopyProperty(service, property) as? [[String: NSNumber]] else { continue }
            let kept = without(group, map)
            guard kept.count != map.count else { continue }
            guard IOHIDServiceClientSetProperty(service, property, kept as CFArray) else { return nil }
            changed = true
        }
        return changed
    }
}
