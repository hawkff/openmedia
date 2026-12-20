@testable import OpenMediaCore
import Testing

private enum WriteFailure: Error { case rejected }

struct VolumeTests {
    @Test func preflightFailureDoesNotAttemptWriteOrRestore() throws {
        let changes = try VolumeMath.changes(for: [.init(element: 0, value: 0.4)], target: 0.8)
        var writes = 0
        #expect(throws: WriteFailure.rejected) {
            try VolumeMath.apply(changes, validate: { _ in
                throw WriteFailure.rejected
            }, write: { _, _ in writes += 1 })
        }
        #expect(writes == 0)
    }

    @Test func boundsAndNonFiniteInputs() throws {
        #expect(try VolumeMath.bounded(-1) == 0)
        #expect(try VolumeMath.bounded(2) == 1)
        #expect(try VolumeMath.bounded(0.42) == 0.42)
        #expect(throws: VolumeError.nonFinite) { try VolumeMath.bounded(.nan) }
        #expect(throws: VolumeError.nonFinite) { try VolumeMath.bounded(.infinity) }
    }

    @Test func stereoBalanceIsPreserved() throws {
        let changes = try VolumeMath.changes(
            for: [.init(element: 1, value: 0.8), .init(element: 2, value: 0.4)],
            target: 0.4
        )
        #expect(changes.map(\.requested) == [0.4, 0.2])
    }

    @Test func silenceCanBeRaised() throws {
        let changes = try VolumeMath.changes(
            for: [.init(element: 1, value: 0), .init(element: 2, value: 0)],
            target: 0.3
        )
        #expect(changes.map(\.requested) == [0.3, 0.3])
    }

    @Test func invalidHardwareValuesAreRejected() {
        #expect(throws: VolumeError.invalidChannels) {
            try VolumeMath.changes(for: [], target: 0.5)
        }
        #expect(throws: VolumeError.invalidChannels) {
            try VolumeMath.changes(
                for: [.init(element: 1, value: 0.5), .init(element: 1, value: 0.5)], target: 0.5
            )
        }
        #expect(throws: VolumeError.invalidChannels) {
            try VolumeMath.changes(for: [.init(element: 1, value: .nan)], target: 0.5)
        }
    }

    @Test func failedWriteRestoresEveryAttemptedChannel() throws {
        let changes = try VolumeMath.changes(
            for: [.init(element: 1, value: 0.4), .init(element: 2, value: 0.2)], target: 0.8
        )
        var values: [UInt32: Double] = [1: 0.4, 2: 0.2]
        var attempts: [UInt32] = []
        #expect(throws: WriteFailure.rejected) {
            try VolumeMath.apply(changes) { element, value in
                attempts.append(element)
                values[element] = value
                if element == 2, value > 0.2 {
                    throw WriteFailure.rejected
                }
            }
        }
        #expect(attempts == [1, 2, 2, 1])
        #expect(values == [1: 0.4, 2: 0.2])
    }

    @Test func rollbackFailureIsReported() throws {
        let changes = try VolumeMath.changes(for: [.init(element: 0, value: 0.2)], target: 0.4)
        var attempts = 0
        #expect(throws: VolumeError.rollbackFailed) {
            try VolumeMath.apply(changes) { _, _ in
                attempts += 1
                throw WriteFailure.rejected
            }
        }
        #expect(attempts == 2)
    }

    @Test func snapshotLabelsHandleUnknownAndInvalidValues() {
        #expect(AudioSnapshot.preview.percentage == 50)
        let invalid = AudioSnapshot(
            deviceID: 1, deviceName: "Sample", channels: [.init(element: 0, value: .nan)],
            canSetVolume: false, isMuted: nil, canSetMute: false
        )
        #expect(invalid.volume == nil)
        #expect(invalid.percentage == nil)
        #expect(invalid.symbol == "speaker.fill")
    }
}
