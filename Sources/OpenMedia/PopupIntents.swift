import AppIntents
import AppKit

enum PopupGroup: String, AppEnum {
    case volume, display, keyboard, media, alerts

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        "Pop-up"
    }

    static var caseDisplayRepresentations: [Self: DisplayRepresentation] {
        [.volume: "Volume", .display: "Display brightness", .keyboard: "Keyboard brightness", .media: "Now Playing", .alerts: "Device alerts"]
    }
}

@MainActor
protocol PopupIntentHandling {
    func setPopup(_ group: PopupGroup, enabled: Bool)
    func showCurrentTrack(seconds: Double?) throws
    func applyFocus(_ hidden: Set<PopupGroup>)
}

enum PopupIntentError: LocalizedError, Equatable {
    case notRunning, playerUnavailable(String), duration

    var errorDescription: String? {
        switch self {
        case .notRunning: "OpenMedia is not ready."
        case let .playerUnavailable(message): message
        case .duration: "Choose a duration between 0.5 and 5 seconds."
        }
    }
}

@MainActor private func handler() throws -> any PopupIntentHandling {
    guard let delegate = NSApplication.shared.delegate as? any PopupIntentHandling else { throw PopupIntentError.notRunning }
    return delegate
}

struct ConfigurePopupIntent: AppIntent {
    static var title: LocalizedStringResource {
        "Set OpenMedia Pop-up"
    }

    static var description: IntentDescription {
        "Turn volume, display, keyboard, track, or device alerts on or off."
    }

    @Parameter(title: "Pop-up") var group: PopupGroup
    @Parameter(title: "Enabled") var enabled: Bool

    @MainActor func perform() async throws -> some IntentResult {
        try handler().setPopup(group, enabled: enabled)
        return .result()
    }
}

struct RevealTrackIntent: AppIntent {
    static var title: LocalizedStringResource {
        "Show Now Playing in OpenMedia"
    }

    @Parameter(title: "Duration in seconds") var seconds: Double?

    @MainActor func perform() async throws -> some IntentResult {
        if let seconds, !seconds.isFinite || !(0.5 ... 5).contains(seconds) {
            throw PopupIntentError.duration
        }
        try handler().showCurrentTrack(seconds: seconds)
        return .result()
    }
}

struct OpenMediaFocus: SetFocusFilterIntent {
    static var title: LocalizedStringResource {
        "Filter OpenMedia Pop-ups"
    }

    var displayRepresentation: DisplayRepresentation {
        "Filter OpenMedia pop-ups"
    }

    @Parameter(title: "Hide volume", default: false) var hideVolume: Bool
    @Parameter(title: "Hide display brightness", default: false) var hideDisplay: Bool
    @Parameter(title: "Hide keyboard brightness", default: false) var hideKeyboard: Bool
    @Parameter(title: "Hide automatic track pop-ups", default: false) var hideMedia: Bool

    @Parameter(title: "Hide device alerts", default: false) var hideAlerts: Bool

    var hidden: Set<PopupGroup> {
        var groups = Set<PopupGroup>()
        if hideVolume {
            groups.insert(.volume)
        }
        if hideDisplay {
            groups.insert(.display)
        }
        if hideKeyboard {
            groups.insert(.keyboard)
        }
        if hideMedia {
            groups.insert(.media)
        }
        if hideAlerts { groups.insert(.alerts) }
        return groups
    }

    @MainActor func perform() async throws -> some IntentResult {
        try handler().applyFocus(hidden)
        return .result()
    }
}
