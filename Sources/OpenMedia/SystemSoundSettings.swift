import Combine
import Foundation

@MainActor
final class SystemSoundSettings: ObservableObject {
    @Published private(set) var feedbackEnabled = false
    @Published private(set) var errorMessage: String?
    private let read: @MainActor () -> Bool
    private let write: @MainActor (Bool) throws -> Void

    init(
        read: @escaping @MainActor () -> Bool = SystemSoundSettings.readFeedback,
        write: @escaping @MainActor (Bool) throws -> Void = SystemSoundSettings.writeFeedback
    ) {
        self.read = read
        self.write = write
        refresh()
    }

    func refresh() {
        feedbackEnabled = read()
    }

    func setFeedback(_ enabled: Bool) {
        do {
            try write(enabled)
            errorMessage = nil
        } catch {
            errorMessage = "macOS did not confirm the sound preference. Check Sound in System Settings."
        }
        refresh()
    }

    private static func readFeedback() -> Bool {
        (CFPreferencesCopyValue(
            "com.apple.sound.beep.feedback" as CFString, kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser, kCFPreferencesAnyHost
        ) as? NSNumber)?.boolValue ?? false
    }

    private static func writeFeedback(_ enabled: Bool) throws {
        CFPreferencesSetValue(
            "com.apple.sound.beep.feedback" as CFString, NSNumber(value: enabled ? 1 : 0),
            kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost
        )
        guard CFPreferencesSynchronize(
            kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost
        ) else { throw CocoaError(.fileWriteUnknown) }
    }
}
