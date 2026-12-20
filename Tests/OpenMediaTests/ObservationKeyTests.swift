@testable import OpenMedia
import OpenMediaCore
import Testing

struct ObservationKeyTests {
    private func snapshot(muted: Bool?, value: Double = 0.4, device: UInt32 = 7) -> AudioSnapshot {
        AudioSnapshot(
            deviceID: device, deviceName: "Sample", channels: [.init(element: 0, value: value)],
            canSetVolume: true, isMuted: muted, canSetMute: muted != nil
        )
    }

    @Test func muteAvailabilityChangesTheRequiredListeners() {
        #expect(
            AudioObservationKey(snapshot(muted: nil), muteAvailable: false)
                != AudioObservationKey(snapshot(muted: false), muteAvailable: true)
        )
    }

    @Test func failedMuteReadKeepsAnAvailablePropertyListener() {
        #expect(
            AudioObservationKey(snapshot(muted: nil), muteAvailable: true)
                == AudioObservationKey(snapshot(muted: false), muteAvailable: true)
        )
    }

    @Test func valueChangesReuseListeners() {
        #expect(
            AudioObservationKey(snapshot(muted: false), muteAvailable: true)
                == AudioObservationKey(snapshot(muted: true, value: 0.8), muteAvailable: true)
        )
    }

    @Test func changedOutputRequiresNewListeners() {
        #expect(
            AudioObservationKey(snapshot(muted: false), muteAvailable: true)
                != AudioObservationKey(snapshot(muted: false, device: 8), muteAvailable: true)
        )
    }
}
