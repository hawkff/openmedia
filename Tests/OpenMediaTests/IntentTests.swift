import AppIntents
@testable import OpenMedia
import Testing

struct IntentTests {
    @Test func focusFlagsDoNotEnableOrDisablePreferences() {
        let filter = OpenMediaFocus()
        #expect(filter.hidden.isEmpty)
        filter.hideDisplay = true
        filter.hideMedia = true
        #expect(filter.hidden == [.display, .media])
        filter.hideDisplay = false
        #expect(filter.hidden == [.media])
        filter.hideAlerts = true
        #expect(filter.hidden == [.media, .alerts])
    }

    @Test @MainActor func invalidDurationFailsBeforeLookingUpThePlayer() async {
        let intent = RevealTrackIntent()
        intent.seconds = -1
        await #expect(throws: PopupIntentError.duration) { _ = try await intent.perform() }
    }
}
