import Foundation

enum InputSource: String, CaseIterable {
    case system = "macOS"
    case direct = "OpenMedia Direct"
    case betterDisplay = "BetterDisplay"
    case lunar = "Lunar"

    /// The name in Settings. Raw values are saved preferences.
    var title: String { self == .direct ? "OpenMedia" : rawValue }

    /// Bundle identifiers of the app this source listens to.
    var apps: [String] {
        switch self {
        case .system, .direct: []
        case .betterDisplay: ["pro.betterdisplay.BetterDisplay", "com.betterdisplay.BetterDisplay"]
        case .lunar: ["fyi.lunar.Lunar"]
        }
    }

    /// Built-in sources, apps that are installed and the saved choice.
    static func choices(keeping current: InputSource, installed: (String) -> Bool) -> [InputSource] {
        allCases.filter { $0 == current || $0.apps.isEmpty || $0.apps.contains(where: installed) }
    }
}

struct ExternalAdjustment: Equatable {
    enum Level: Equatable {
        case volume(Double), brightness(Double), mute(Bool)
    }

    let displayID: UInt32?
    let level: Level

    private struct OSD: Decodable {
        let controlTarget: String?
        let displayID: UInt32?
        let value: Double?
        let maxValue: Double?
        let systemIconID: Int?
    }

    static func betterDisplay(_ json: String) -> Self? {
        guard json.utf8.count <= 4096,
              let osd = try? JSONDecoder().decode(OSD.self, from: Data(json.utf8)) else { return nil }
        if osd.systemIconID == 4 {
            return Self(displayID: osd.displayID, level: .mute(true))
        }
        guard let value = osd.value, let max = osd.maxValue, max.isFinite, max > 0,
              value.isFinite, (0 ... max).contains(value) else { return nil }
        let fraction = value / max
        let level: Level
        switch (osd.controlTarget, osd.systemIconID) {
        case ("combinedBrightness", _), ("hardwareBrightness", _), ("softwareBrightness", _), (nil, 1): level = .brightness(fraction)
        case ("volume", _), (nil, 3): level = .volume(fraction)
        default: return nil
        }
        return Self(displayID: osd.displayID, level: level)
    }

    private struct LunarChange: Decodable {
        let display: UInt32
        let brightness: Double?
        let volume: Double?
        let mute: Bool?
    }

    static func lunar(_ line: Data) -> Self? {
        guard line.count <= 4096, let change = try? JSONDecoder().decode(LunarChange.self, from: line) else { return nil }
        let level: Level
        switch (change.brightness, change.volume, change.mute) {
        case let (value?, nil, nil) where (-1 ... 2).contains(value): level = .brightness(value)
        case let (nil, value?, nil) where (0 ... 1).contains(value): level = .volume(value)
        case let (nil, nil, muted?): level = .mute(muted)
        default: return nil
        }
        return Self(displayID: change.display, level: level)
    }

    var isBrightness: Bool {
        if case .brightness = level {
            return true
        }
        return false
    }
}
