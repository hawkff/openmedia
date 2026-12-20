@testable import OpenMedia
import OpenMediaCore
import Testing

@Suite(.serialized) @MainActor
struct BrightnessControllerTests {
    @Test func directBrightnessIsBoundToTheObservedDisplay() throws {
        let backend = StubBrightnessBackend()
        let controller = BrightnessController(backend: backend) { _, _ in }
        #expect(controller.directAction() == nil)
        controller.setSystemObservation(false, direct: true)
        defer { controller.stop() }
        let adjust = try #require(controller.directAction())
        backend.value = 0.75
        adjust(-1.0 / 64)
        #expect(backend.writes == [0.734375])
        backend.targets = []
        adjust(1.0 / 16)
        #expect(backend.writes.count == 1)
        #expect(controller.directAction() == nil)
    }

    @Test func launchAndPreviewNeverWrite() {
        let backend = StubBrightnessBackend()
        var shown: [Bool] = []
        let controller = BrightnessController(backend: backend) { _, preview in shown.append(preview) }
        #expect(backend.reads == 0)
        controller.preview()
        controller.start()
        defer { controller.stop() }
        controller.preview()
        #expect(backend.reads == 1)
        #expect(backend.writes.isEmpty)
        #expect(shown == [true, true])
    }

    @Test func writesShowReadbackNotRequestedValue() {
        let backend = StubBrightnessBackend()
        var shown: [Double] = []
        let controller = BrightnessController(backend: backend) { snapshot, _ in shown.append(snapshot.value) }
        controller.start()
        defer { controller.stop() }
        controller.setBrightness(0.8, expectedDisplay: backend.targets[0].id)
        #expect(backend.writes == [0.8])
        #expect(controller.snapshot?.value == 0.4)
        #expect(shown == [0.4])
        controller.setBrightness(.nan, expectedDisplay: backend.targets[0].id)
        #expect(backend.writes.count == 1)
    }

    @Test func disconnectedSelectionDoesNotRetargetWrites() {
        let backend = StubBrightnessBackend()
        let controller = BrightnessController(backend: backend) { _, _ in }
        controller.start()
        defer { controller.stop() }
        let old = backend.targets[0].id
        let replacement = DisplayTarget(id: .init(displayID: 8, uuid: "second"), name: "Second display")
        backend.targets = [replacement]
        controller.retry()
        #expect(controller.selected == nil)
        #expect(controller.snapshot == nil)
        controller.select(replacement.id)
        controller.setBrightness(0.6, expectedDisplay: old)
        #expect(backend.writes.isEmpty)
        controller.setBrightness(0.6, expectedDisplay: replacement.id)
        #expect(backend.writes == [0.6])
    }

    @Test func failedReadDisablesWritesUntilStateRecovers() {
        let backend = StubBrightnessBackend()
        let controller = BrightnessController(backend: backend) { _, _ in }
        backend.error = .readFailed(1000)
        controller.start()
        defer { controller.stop() }
        #expect(controller.snapshot == nil)
        controller.setBrightness(0.6, expectedDisplay: backend.targets[0].id)
        #expect(backend.writes.isEmpty)
        backend.error = nil
        controller.retry()
        #expect(controller.snapshot?.value == 0.4)
        #expect(controller.errorMessage == nil)
        backend.error = .writeFailed(1000)
        controller.setBrightness(0.6, expectedDisplay: backend.targets[0].id)
        #expect(controller.errorMessage != nil)
    }

    @Test func successfulPollingClearsReadFailure() async throws {
        let backend = StubBrightnessBackend()
        let controller = BrightnessController(backend: backend) { _, _ in }
        backend.error = .readFailed(1000)
        controller.start()
        defer { controller.stop() }
        #expect(controller.snapshot == nil)
        #expect(controller.errorMessage != nil)
        backend.error = nil
        try await Task.sleep(nanoseconds: 1_200_000_000)
        #expect(controller.snapshot?.value == 0.4)
        #expect(controller.errorMessage == nil)
    }

    @Test func writeFailureSurvivesPollingUntilSuccessfulWrite() async throws {
        let backend = StubBrightnessBackend()
        let controller = BrightnessController(backend: backend) { _, _ in }
        controller.start()
        defer { controller.stop() }
        backend.writeError = .writeFailed(1000)
        controller.setBrightness(0.6, expectedDisplay: backend.targets[0].id)
        #expect(controller.snapshot?.value == 0.4)
        let warning = controller.errorMessage
        #expect(warning != nil)
        try await Task.sleep(nanoseconds: 1_200_000_000)
        #expect(controller.errorMessage == warning)
        backend.writeError = nil
        controller.setBrightness(0.6, expectedDisplay: backend.targets[0].id)
        #expect(controller.errorMessage == nil)
    }

    @Test func explicitRefreshAndSelectionAcknowledgeWriteFailure() {
        let backend = StubBrightnessBackend()
        let controller = BrightnessController(backend: backend) { _, _ in }
        controller.start()
        defer { controller.stop() }
        backend.writeError = .writeFailed(1000)
        controller.setBrightness(0.6, expectedDisplay: backend.targets[0].id)
        controller.retry()
        #expect(controller.errorMessage == nil)
        controller.setBrightness(0.6, expectedDisplay: backend.targets[0].id)
        #expect(controller.errorMessage != nil)
        controller.select(backend.targets[0].id)
        #expect(controller.errorMessage == nil)
    }

    @Test func returningDisplaysRequireSelectionAndReplaceConnectionError() async throws {
        let backend = StubBrightnessBackend()
        let target = backend.targets[0]
        backend.targets = []
        let controller = BrightnessController(backend: backend) { _, _ in }
        controller.start()
        defer { controller.stop() }
        #expect(controller.errorMessage == "No identifiable display is connected.")
        backend.targets = [target]
        try await Task.sleep(nanoseconds: 1_200_000_000)
        #expect(controller.targets == [target])
        #expect(controller.selected == nil)
        #expect(controller.errorMessage == "Choose a display.")
        controller.setBrightness(0.6, expectedDisplay: target.id)
        #expect(backend.writes.isEmpty)
    }

    @Test func nativeObservationRevealsOnlyChangesAndStopsWhenUnused() async throws {
        let backend = StubBrightnessBackend()
        var shown: [Double] = []
        let controller = BrightnessController(backend: backend) { value, _ in shown.append(value.value) }
        controller.setSystemObservation(true)
        #expect(shown.isEmpty)
        backend.value = 0.6
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(shown == [0.6])
        controller.setSystemObservation(false)
        let reads = backend.reads
        backend.value = 0.8
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(backend.reads == reads)
        #expect(backend.writes.isEmpty)
    }

    @Test func multipleViewsKeepObservationAliveAndRememberSelection() {
        let backend = StubBrightnessBackend()
        var selected: DisplayIdentity?
        let controller = BrightnessController(backend: backend, selectionChanged: { selected = $0 }, present: { _, _ in })
        controller.beginUpdates()
        controller.beginUpdates()
        controller.endUpdates()
        controller.select(backend.targets[0].id)
        #expect(selected == backend.targets[0].id)
        controller.setBrightness(0.6, expectedDisplay: backend.targets[0].id)
        #expect(backend.writes == [0.6])
        controller.endUpdates()
        controller.setBrightness(0.8, expectedDisplay: backend.targets[0].id)
        #expect(backend.writes == [0.6])
    }

    @Test func missingPreferredDisplayDoesNotSelectAnother() {
        let backend = StubBrightnessBackend()
        let controller = BrightnessController(backend: backend, preferredDisplayUUID: "missing") { _, _ in }
        controller.start()
        defer { controller.stop() }
        #expect(controller.selected == nil)
        #expect(controller.snapshot == nil)
        #expect(backend.writes.isEmpty)
    }

    @Test func stoppingCancelsPollingAndWrites() async throws {
        let backend = StubBrightnessBackend()
        let controller = BrightnessController(backend: backend) { _, _ in }
        controller.start()
        controller.stop()
        let reads = backend.reads
        controller.setBrightness(0.6, expectedDisplay: backend.targets[0].id)
        try await Task.sleep(nanoseconds: 1_100_000_000)
        #expect(backend.reads == reads)
        #expect(backend.writes.isEmpty)
    }
}

@MainActor
private final class StubBrightnessBackend: BrightnessBackend {
    var targets = [DisplayTarget(id: .init(displayID: 7, uuid: "first"), name: "Test display")]
    var value = 0.4
    var reads = 0
    var writes: [Double] = []
    var error: BrightnessError?
    var writeError: BrightnessError?

    func displays() -> [DisplayTarget] {
        targets
    }

    func read(_ target: DisplayTarget) throws -> BrightnessSnapshot {
        reads += 1
        if let error {
            throw error
        }
        return BrightnessSnapshot(target: target, value: value)
    }

    func setBrightness(_ value: Double, expectedDisplay _: DisplayIdentity) throws {
        if let writeError {
            throw writeError
        }
        if let error {
            throw error
        }
        writes.append(value)
    }
}
