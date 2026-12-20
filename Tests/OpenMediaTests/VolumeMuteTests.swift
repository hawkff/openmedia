@testable import OpenMedia
import OpenMediaCore
import Testing

@MainActor
struct VolumeMuteTests {
    @Test func directMutesAtDisplayedZeroAndResumesWithoutIntermediateFeedback() throws {
        let backend = StubBackend()
        var readings = [AudioSnapshot]()
        let controller = AudioController(backend: backend) { reading, _ in readings.append(reading) }
        controller.start()
        defer { controller.stop() }
        controller.setVolume(0.065)
        let down = try #require(controller.directAction(for: .quieter))
        readings.removeAll()
        down(-1.0 / 16)
        #expect(readings.count == 1)
        #expect(readings.first?.percentage == 0 && readings.first?.isMuted == true)
        down(-1.0 / 16)
        down(-1.0 / 16)
        #expect(backend.muteWrites == [true])
        let up = try #require(controller.directAction(for: .louder))
        up(1.0 / 64)
        #expect(readings.last?.percentage == 2 && readings.last?.isMuted == false)
        #expect(backend.muteWrites == [true, false])
    }

    @Test func sliderHonorsRoundingAndLeavesManualMuteAtNonzeroLevelsAlone() throws {
        let backend = StubBackend()
        let controller = AudioController(backend: backend) { _, _ in }
        controller.start()
        defer { controller.stop() }
        controller.setVolume(0.004)
        controller.setVolume(0.005)
        #expect(backend.muteWrites == [true, false])
        controller.setMuted(true)
        controller.setVolume(0.6)
        #expect(controller.snapshot?.isMuted == true)
        controller.setVolume(0)
        controller.setMuted(false)
        #expect(controller.snapshot?.isMuted == false)
        let down = try #require(controller.directAction(for: .quieter))
        down(-1.0 / 16)
        #expect(controller.snapshot?.isMuted == true)
        #expect(backend.writes == [0.004, 0.005, 0.6, 0])
    }

    @Test func zeroUsesReadbackAndNeverMutesAnUnsupportedOrReplacementOutput() {
        let backend = StubBackend()
        let controller = AudioController(backend: backend) { _, _ in }
        controller.start()
        defer { controller.stop() }
        func silent(_ device: UInt32, writable: Bool) -> AudioSnapshot {
            AudioSnapshot(
                deviceID: device, deviceName: "Output", channels: [.init(element: 0, value: 0)],
                canSetVolume: true, isMuted: false, canSetMute: writable
            )
        }
        backend.volumeReadback = silent(7, writable: false)
        controller.setVolume(0)
        #expect(backend.muteWrites.isEmpty && controller.errorMessage == nil)
        backend.volumeReadback = silent(7, writable: true)
        controller.setVolume(0.01)
        #expect(backend.muteWrites == [true])
        backend.volumeReadback = silent(8, writable: true)
        controller.setVolume(0)
        #expect(backend.muteWrites == [true])
        #expect(controller.snapshot?.deviceID == 8 && controller.errorMessage != nil)
    }

    @Test func muteFailureAtZeroKeepsTheActualOutputState() {
        let backend = StubBackend()
        let controller = AudioController(backend: backend) { _, _ in }
        controller.start()
        defer { controller.stop() }
        backend.muteFailure = AudioFailure.unsupported
        controller.setVolume(0)
        #expect(controller.snapshot?.percentage == 0)
        #expect(controller.snapshot?.isMuted == false)
        #expect(controller.errorMessage != nil)
    }

    @Test func failedUnmuteOnlyRetriesOnTheSameOutputWithoutAnExplicitMute() {
        let backend = StubBackend()
        let controller = AudioController(backend: backend) { _, _ in }
        controller.start()
        defer { controller.stop() }
        func failResume() {
            controller.setVolume(0)
            backend.muteFailure = AudioFailure.unsupported
            controller.setVolume(0.2)
            #expect(controller.errorMessage != nil && controller.snapshot?.percentage == 20)
            backend.muteFailure = nil
            backend.onChange?()
            #expect(controller.snapshot?.isMuted == true)
        }
        failResume()
        controller.setVolume(0.2)
        #expect(controller.snapshot?.isMuted == false)
        failResume()
        controller.setMuted(true)
        controller.setVolume(0.3)
        #expect(controller.snapshot?.isMuted == true)
        failResume()
        let original = backend.snapshot
        backend.snapshot = .preview
        backend.onChange?()
        backend.snapshot = original
        backend.onChange?()
        controller.setVolume(0.4)
        #expect(controller.snapshot?.isMuted == true)
    }
}
