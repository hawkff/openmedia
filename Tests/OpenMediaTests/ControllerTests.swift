import AppKit
@testable import OpenMedia
import OpenMediaCore
import Testing

@MainActor
final class StubBackend: AudioBackend {
    var snapshot = AudioSnapshot(
        deviceID: 7, deviceName: "Sample output", channels: [.init(element: 0, value: 0.4)],
        canSetVolume: true, isMuted: false, canSetMute: true
    )
    var onChange: (@MainActor () -> Void)?
    var readFailure: Error?
    var writeFailure: Error?
    var volumeReadback: AudioSnapshot?
    var muteFailure: Error?
    var muteWrites = [Bool]()
    var reads = 0
    var writeAttempts = 0
    var writes: [Double] = []
    var expectedDevices: [UInt32] = []

    func start(onChange: @escaping @MainActor () -> Void) throws {
        self.onChange = onChange
    }

    func stop() {
        onChange = nil
    }

    func read() throws -> AudioSnapshot {
        reads += 1
        if let readFailure {
            throw readFailure
        }
        return snapshot
    }

    func setVolume(_ value: Double, expectedDevice: UInt32) throws {
        writeAttempts += 1
        if let writeFailure {
            throw writeFailure
        }
        writes.append(value)
        expectedDevices.append(expectedDevice)
        snapshot = volumeReadback ?? AudioSnapshot(
            deviceID: snapshot.deviceID, deviceName: snapshot.deviceName,
            channels: [.init(element: 0, value: value)], canSetVolume: snapshot.canSetVolume,
            isMuted: snapshot.isMuted, canSetMute: snapshot.canSetMute
        )
    }

    func setMuted(_ muted: Bool, expectedDevice: UInt32) throws {
        if let muteFailure { throw muteFailure }
        muteWrites.append(muted)
        if let writeFailure {
            throw writeFailure
        }
        expectedDevices.append(expectedDevice)
        snapshot = AudioSnapshot(
            deviceID: snapshot.deviceID, deviceName: snapshot.deviceName,
            channels: snapshot.channels, canSetVolume: snapshot.canSetVolume,
            isMuted: muted, canSetMute: snapshot.canSetMute
        )
    }
}

@MainActor
struct ControllerTests {
    @Test func pendingFocusKeepsLevelFeedbackAvailableButHidesTrackDetails() throws {
        _ = NSApplication.shared
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let delegate = AppDelegate(defaults: defaults, audioBackend: StubBackend())
        delegate.controller.start()
        defer {
            delegate.controller.stop()
            delegate.hud.stop()
            defaults.removePersistentDomain(forName: suite)
        }
        #expect(delegate.focusHidden == [.media])
        delegate.controller.setVolume(0.6)
        #expect(delegate.hud.isVisible)
        delegate.applyFocus([.media])
        #expect(delegate.hud.isVisible)
        delegate.applyFocus([])
        #expect(delegate.hud.isVisible)
        delegate.applyFocus([.volume, .display])
        #expect(delegate.focusHidden == [.volume, .display])
        #expect(!delegate.hud.isVisible)
        delegate.controller.setVolume(0.8)
        #expect(!delegate.hud.isVisible)
        delegate.controller.preview()
        #expect(delegate.hud.isVisible)
        delegate.applyFocus([])
        #expect(delegate.focusHidden.isEmpty)
    }

    @Test func failedExplicitRefreshDoesNotUnlockRecovery() {
        let backend = StubBackend()
        let controller = AudioController(backend: backend) { _, _ in }
        controller.start()
        backend.writeFailure = VolumeError.rollbackFailed
        controller.setVolume(0.9)
        let warning = controller.errorMessage
        backend.readFailure = AudioFailure.noOutput
        controller.retry()
        #expect(controller.requiresRefresh)
        #expect(controller.errorMessage == warning)
        backend.readFailure = nil
        backend.onChange?()
        #expect(controller.requiresRefresh)
        #expect(controller.errorMessage == warning)
        controller.setVolume(0.5)
        #expect(backend.writeAttempts == 1)
        backend.writeFailure = nil
        controller.retry()
        #expect(!controller.requiresRefresh)
        #expect(controller.errorMessage == nil)
    }

    @Test func rollbackWarningSurvivesNotificationsUntilRefresh() {
        let backend = StubBackend()
        let controller = AudioController(backend: backend) { _, _ in }
        controller.start()
        backend.writeFailure = VolumeError.rollbackFailed
        controller.setVolume(0.9)
        let warning = controller.errorMessage
        #expect(warning != nil)
        #expect(controller.requiresRefresh)
        backend.onChange?()
        #expect(controller.errorMessage == warning)
        controller.setVolume(0.8)
        #expect(backend.writeAttempts == 1)
        backend.writeFailure = nil
        controller.retry()
        #expect(!controller.requiresRefresh)
        #expect(controller.errorMessage == nil)
        controller.setVolume(0.5)
        #expect(backend.writes == [0.5])
    }

    @Test func directVolumeFollowsReadbackButNeverFollowsADeviceSwitch() throws {
        let backend = StubBackend()
        var last: AudioSnapshot?
        let controller = AudioController(backend: backend) { last = $1 == .preview ? nil : $0 }
        controller.start()
        defer { controller.stop() }
        let louder = try #require(controller.directAction(for: .louder))
        let mute = try #require(controller.directAction(for: .mute))
        mute(0)
        #expect(last?.isMuted == true)
        louder(1.0 / 16)
        #expect(backend.writes == [0.4625])
        #expect(last?.isMuted == false)
        backend.snapshot = .preview
        louder(1.0 / 16)
        mute(0)
        #expect(backend.expectedDevices == [7, 7, 7])
        #expect(controller.directAction(for: .mute) == nil)
        #expect(controller.directAction(for: .louder) == nil)
    }

    @Test func onlyExtraLouderPressesAtFullVolumeProduceLimitFeedback() throws {
        let backend = StubBackend()
        var events = [VolumeFeedback]()
        let controller = AudioController(backend: backend) { _, event in events.append(event) }
        controller.start()
        defer { controller.stop() }
        let louder = try #require(controller.directAction(for: .louder))
        controller.setVolume(0.9375)
        louder(0.0625)
        controller.preview()
        louder(0.0625)
        louder(0.015625)
        #expect(events == [.change, .change, .preview, .upperLimit, .upperLimit])
        #expect(backend.writes == [0.9375, 1])
        controller.setMuted(true)
        louder(0.0625)
        #expect(events.last == .change)
        #expect(controller.snapshot?.isMuted == false)
        let quieter = try #require(controller.directAction(for: .quieter))
        quieter(-0.0625)
        #expect(events.last == .change)
        #expect(backend.writes.last == 0.9375)
    }

    @Test func startupReadsWithoutWritingOrShowingHUD() {
        let backend = StubBackend()
        var presentations = 0
        let controller = AudioController(backend: backend) { _, _ in presentations += 1 }
        controller.start()
        #expect(controller.snapshot?.percentage == 40)
        #expect(backend.writes.isEmpty)
        #expect(presentations == 0)
        controller.stop()
    }

    @Test func previewNeverChangesHardware() {
        let backend = StubBackend()
        backend.readFailure = AudioFailure.noOutput
        var preview = false
        let controller = AudioController(backend: backend) { snapshot, feedback in
            preview = feedback == .preview && snapshot.deviceID == 0
        }
        controller.start()
        controller.preview()
        #expect(preview)
        #expect(backend.writes.isEmpty)
        #expect(controller.snapshot == nil)
    }

    @Test func invalidInputDoesNotReachBackend() {
        let backend = StubBackend()
        let controller = AudioController(backend: backend) { _, _ in }
        controller.start()
        controller.setVolume(.nan)
        #expect(backend.writes.isEmpty)
        #expect(controller.errorMessage != nil)
    }

    @Test func writesCarryExpectedOutputIdentity() {
        let backend = StubBackend()
        let controller = AudioController(backend: backend) { _, _ in }
        controller.start()
        controller.setVolume(0.6)
        #expect(backend.writes == [0.6])
        #expect(backend.expectedDevices == [7])
        #expect(controller.snapshot?.percentage == 60)
    }

    @Test func staleQueuedCallbackIsIgnoredAfterStop() {
        let backend = StubBackend()
        let controller = AudioController(backend: backend) { _, _ in }
        controller.start()
        let callback = backend.onChange
        controller.stop()
        let reads = backend.reads
        callback?()
        #expect(backend.reads == reads)
    }

    @Test func failedWriteReloadsHardwareInsteadOfInventingSuccess() {
        let backend = StubBackend()
        let controller = AudioController(backend: backend) { _, _ in }
        controller.start()
        backend.writeFailure = AudioFailure.outputChanged
        controller.setVolume(0.9)
        #expect(controller.snapshot?.percentage == 40)
        #expect(controller.errorMessage?.contains("changed") == true)
        #expect(backend.writes.isEmpty)
    }

    @Test func nativeChangesDoNotDuplicateHUDWithoutSuppression() {
        let backend = StubBackend()
        var presentations = 0
        let controller = AudioController(backend: backend) { _, _ in presentations += 1 }
        controller.start()
        defer { controller.stop() }
        backend.snapshot = AudioSnapshot(
            deviceID: 7, deviceName: "Sample output", channels: [.init(element: 0, value: 0.5)],
            canSetVolume: true, isMuted: false, canSetMute: true
        )
        backend.onChange?()
        #expect(presentations == 0)
        #expect(controller.snapshot?.percentage == 50)
        controller.observeSystemChanges = true
        backend.snapshot = AudioSnapshot(
            deviceID: 7, deviceName: "Sample output", channels: [.init(element: 0, value: 0.6)],
            canSetVolume: true, isMuted: false, canSetMute: true
        )
        backend.onChange?()
        #expect(presentations == 1)
    }

    @Test func duplicateNotificationsDoNotRepeatHUD() {
        let backend = StubBackend()
        var presentations = 0
        let controller = AudioController(backend: backend) { _, _ in presentations += 1 }
        controller.start()
        defer { controller.stop() }
        controller.observeSystemChanges = true
        backend.snapshot = AudioSnapshot(
            deviceID: 7, deviceName: "Sample output", channels: [.init(element: 0, value: 0.6)],
            canSetVolume: true, isMuted: false, canSetMute: true
        )
        backend.onChange?()
        backend.onChange?()
        #expect(presentations == 1)
    }
}
