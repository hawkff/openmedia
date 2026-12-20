import Foundation
@testable import OpenMedia
import OpenMediaCore
import Testing

@MainActor
struct GuardHandshakeTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENMEDIA_TEST_GUARD"] != nil))
    func appReadsReadyWhileTheRealHelperIsStillRunning() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["OPENMEDIA_TEST_GUARD"])
        let name = "dev.openmedia.hud.test.\(UUID().uuidString)"
        let state = try NativeHUDNotificationState(name: name)
        let suite = "dev.openmedia.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = NativeHUDController(supported: { true }, makeProcess: {
            NativeHUDGuardProcess(executable: URL(fileURLWithPath: path), arguments: ["--test-channel", name])
        }, restore: { Issue.record("The guard should acknowledge its own release") }, recoveryDefaults: defaults)
        controller.setEnabled(true)
        defer { controller.stop() }
        try await wait { controller.isActive }
        #expect(try state.read() == 1)
        controller.setEnabled(false)
        try await wait { !defaults.bool(forKey: "nativeHUDRestorationPending") }
        #expect(try state.read() == 0)
    }

    private func wait(for condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(condition())
    }
}
