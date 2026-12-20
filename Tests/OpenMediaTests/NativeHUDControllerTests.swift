import Foundation
@testable import OpenMedia
import Testing

@Suite(.serialized) @MainActor
struct NativeHUDControllerTests {
    @Test func defaultOffAndUnsupportedNeverLaunchOrRestore() {
        let harness = GuardHarness()
        let controller = harness.controller(supported: false)
        controller.setEnabled(false)
        controller.retry()
        #expect(harness.children.isEmpty)
        controller.setEnabled(true)
        #expect(!controller.isActive)
        #expect(harness.children.isEmpty)
        #expect(harness.restores == 0)
        controller.stop()
    }

    @Test func readinessCanArriveInChunksAndCallbacksSeeCommittedState() {
        let harness = GuardHarness()
        let controller = harness.controller()
        var observed: [Bool] = []
        controller.didChange = { observed.append(controller.isActive) }
        controller.setEnabled(true)
        defer { controller.stop() }
        let child = harness.children[0]
        #expect(!controller.isActive)
        child.output("REA")
        #expect(!controller.isActive)
        child.output("DY\n")
        #expect(controller.isActive)
        #expect(observed.last == true)
        child.output("LOST\nRELEASED\n")
        #expect(!controller.isActive)
        #expect(observed.last == false)
        #expect(controller.statusMessage.contains("changed"))
        child.end()
        #expect(harness.restores == 0)
        #expect(harness.children.count == 1)
    }

    @Test func disableBeforeReadyNeverEnablesCustomHUDs() {
        let harness = GuardHarness()
        let controller = harness.controller()
        controller.setEnabled(true)
        let child = harness.children[0]
        controller.setEnabled(false)
        #expect(child.inputClosed)
        child.output("READY\n")
        #expect(!controller.isActive)
        child.output("RELEASED\n")
        child.end()
        #expect(harness.restores == 0)
    }

    @Test func busyAndStartupDeathNeverClaimOwnershipOrRetryAutomatically() {
        for response in ["ERROR busy\n", "ERROR unavailable\n", ""] {
            let harness = GuardHarness()
            let controller = harness.controller()
            controller.setEnabled(true)
            let child = harness.children[0]
            child.output(response)
            child.end()
            #expect(!controller.isActive)
            #expect(harness.restores == 0)
            #expect(harness.children.count == 1)
            controller.stop()
        }
    }

    @Test func acknowledgedUnexpectedDeathRestoresOnlyOnceInEitherCallbackOrder() {
        for exitFirst in [false, true] {
            let harness = GuardHarness()
            let controller = harness.controller()
            controller.setEnabled(true)
            let child = harness.children[0]
            child.output("READY\n")
            child.end(exitFirst: exitFirst)
            #expect(!controller.isActive)
            #expect(harness.restores == 1)
            child.end()
            #expect(harness.restores == 1)
            controller.stop()
        }
    }

    @Test func lateReadyAfterExitStillAllowsAcknowledgedFallbackButNeverActivation() {
        let harness = GuardHarness()
        let controller = harness.controller()
        controller.setEnabled(true)
        let child = harness.children[0]
        child.emit(.exited)
        child.output("READY\n")
        #expect(!controller.isActive)
        child.emit(.eof)
        #expect(harness.restores == 1)
        controller.stop()
    }

    @Test func rapidToggleAndRetryWaitForOldReleaseAndIgnoreStaleCallbacks() {
        let harness = GuardHarness()
        let controller = harness.controller()
        controller.setEnabled(true)
        let first = harness.children[0]
        first.output("READY\n")
        controller.setEnabled(false)
        controller.setEnabled(true)
        controller.retry()
        #expect(harness.children.count == 1)
        first.output("RELEASED\n")
        first.end()
        #expect(harness.children.count == 2)
        let second = harness.children[1]
        second.output("READY\n")
        first.output("LOST\n")
        first.end()
        #expect(controller.isActive)
        #expect(harness.restores == 0)
        controller.stop()
        second.output("RELEASED\n")
        second.end()
    }

    @Test func boundedAndInvalidOutputCannotActivate() {
        for response in [String(repeating: "X", count: 1025), "invalid\n", "READY"] {
            let harness = GuardHarness()
            let controller = harness.controller()
            controller.setEnabled(true)
            let child = harness.children[0]
            child.output(response)
            child.end()
            #expect(!controller.isActive)
            #expect(child.inputClosed)
            #expect(harness.restores == 0)
            controller.stop()
        }
    }

    @Test func failedHeartbeatDisablesCustomHUDsWithoutRetry() async {
        let harness = GuardHarness()
        let controller = harness.controller()
        controller.setEnabled(true)
        let child = harness.children[0]
        child.failHeartbeat = true
        child.output("READY\n")
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            child.onHeartbeat = { continuation.resume() }
        }
        #expect(child.inputClosed)
        #expect(!controller.isActive)
        #expect(harness.children.count == 1)
        child.output("RELEASED\n")
        child.end()
        #expect(harness.restores == 0)
        controller.stop()
    }

    @Test func failedRestorationRequiresExplicitRecoveryInsteadOfStartingAnotherGuard() {
        let harness = GuardHarness()
        let controller = harness.controller()
        controller.setEnabled(true)
        let child = harness.children[0]
        child.output("READY\n")
        harness.failRestore = true
        child.end()
        #expect(controller.restorationRequired)
        #expect(controller.statusMessage.contains("may still be hidden"))
        controller.retry()
        #expect(harness.children.count == 1)
        controller.setEnabled(false)
        #expect(controller.statusMessage.contains("may still be hidden"))
        #expect(!controller.restoreNativeIndicators())
        #expect(controller.restorationRequired)
        harness.failRestore = false
        #expect(controller.restoreNativeIndicators())
        #expect(!controller.restorationRequired)
        controller.setEnabled(true)
        #expect(harness.children.count == 2)
        controller.stop()
    }

    @Test func acknowledgedRecoverySurvivesRelaunchUntilExplicitRestoration() throws {
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let harness = GuardHarness()
        let first = harness.controller(recoveryDefaults: defaults)
        first.setEnabled(true)
        harness.children[0].output("READY\n")
        #expect(defaults.bool(forKey: "nativeHUDRestorationPending"))
        harness.failRestore = true
        harness.children[0].end()
        first.stop()
        let restored = harness.controller(recoveryDefaults: defaults)
        #expect(restored.restorationRequired)
        restored.setEnabled(true)
        restored.retry()
        #expect(harness.children.count == 1)
        #expect(!restored.restoreNativeIndicators())
        #expect(defaults.bool(forKey: "nativeHUDRestorationPending"))
        harness.failRestore = false
        #expect(restored.restoreNativeIndicators())
        #expect(!defaults.bool(forKey: "nativeHUDRestorationPending"))
        #expect(!harness.controller(recoveryDefaults: defaults).restorationRequired)
    }

    @Test func failedCleanupBeforeReadyRequiresManualRecovery() throws {
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let harness = GuardHarness()
        let controller = harness.controller(recoveryDefaults: defaults)
        controller.setEnabled(true)
        let child = harness.children[0]
        child.output("ERROR unavailable\nERROR restore\n")
        child.end()
        controller.retry()
        #expect(controller.restorationRequired)
        #expect(!controller.isActive && harness.restores == 0 && harness.children.count == 1)
        let next = harness.controller(recoveryDefaults: defaults)
        #expect(next.restorationRequired)
        #expect(next.restoreNativeIndicators())
        #expect(!defaults.bool(forKey: "nativeHUDRestorationPending"))
    }

    @Test func confirmedWatchdogCleanupClearsStaleMarkerWithoutWriting() throws {
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "nativeHUDRestorationPending")
        var readbacks = 0
        let controller = NativeHUDController(
            supported: { true }, makeProcess: { Issue.record("Unexpected guard"); return FakeHUDGuard() },
            restore: { Issue.record("Unexpected state write") }, recoveryDefaults: defaults,
            recoveryReadback: { readbacks += 1; return true }
        )
        #expect(readbacks == 1)
        #expect(!controller.restorationRequired)
        #expect(!defaults.bool(forKey: "nativeHUDRestorationPending"))
        #expect(!controller.isActive)
    }

    @Test func missingHelperAndFailedFallbackAreReported() {
        let harness = GuardHarness()
        harness.failLaunch = true
        let controller = harness.controller()
        controller.setEnabled(true)
        #expect(!controller.isActive)
        #expect(controller.statusMessage.contains("could not launch"))
        #expect(harness.restores == 0)
        harness.failLaunch = false
        controller.retry()
        let child = harness.children[1]
        child.output("READY\n")
        harness.failRestore = true
        child.end()
        #expect(!controller.isActive)
        #expect(controller.statusMessage.contains("Restoration is unconfirmed"))
        #expect(harness.restores == 1)
        controller.stop()
    }
}

extension NativeHUDControllerTests {
    @Test func markerFromAnotherMacOSVersionIsDiscardedWithoutTouchingSharedState() throws {
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "nativeHUDRestorationPending")
        let controller = NativeHUDController(
            supported: { false }, makeProcess: { Issue.record("Unexpected guard"); return FakeHUDGuard() },
            restore: { Issue.record("Unexpected state write") }, recoveryDefaults: defaults,
            recoveryReadback: { Issue.record("Unexpected state read"); return false }
        )
        #expect(!controller.restorationRequired)
        #expect(!defaults.bool(forKey: "nativeHUDRestorationPending"))
    }
}

@MainActor
private final class GuardHarness {
    var children: [FakeHUDGuard] = []
    var restores = 0
    var failLaunch = false
    var failRestore = false

    func controller(supported: Bool = true, recoveryDefaults: UserDefaults? = nil) -> NativeHUDController {
        NativeHUDController(supported: { supported }, makeProcess: {
            let child = FakeHUDGuard()
            child.failLaunch = self.failLaunch
            self.children.append(child)
            return child
        }, restore: {
            self.restores += 1
            if self.failRestore {
                throw CocoaError(.fileWriteNoPermission)
            }
        }, recoveryDefaults: recoveryDefaults)
    }
}

@MainActor
private final class FakeHUDGuard: NativeHUDGuardRunning {
    var inputClosed = false
    var failLaunch = false
    var failHeartbeat = false
    var onHeartbeat: (() -> Void)?
    private var receive: (@MainActor @Sendable (NativeHUDGuardEvent) -> Void)?

    func launch(_ receive: @escaping @MainActor @Sendable (NativeHUDGuardEvent) -> Void) throws {
        if failLaunch {
            throw CocoaError(.fileNoSuchFile)
        }
        self.receive = receive
    }

    func heartbeat() throws {
        onHeartbeat?()
        if failHeartbeat {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    func closeInput() {
        inputClosed = true
    }

    func emit(_ event: NativeHUDGuardEvent) {
        receive?(event)
    }

    func output(_ text: String) {
        emit(.output(Data(text.utf8)))
    }

    func end(exitFirst: Bool = false) {
        if exitFirst {
            emit(.exited)
        }
        emit(.eof)
        emit(.exited)
    }
}
