@testable import OpenMediaCore
import Testing

struct BalanceMemoryTests {
    @Test func zeroThenRaiseKeepsBalanceAndZeroRollbackBaseline() throws {
        var memory = VolumeBalanceMemory()
        let channels = [VolumeChannel(element: 1, value: 0.8), .init(element: 2, value: 0.4)]
        let zero = try memory.changes(deviceID: 7, channels: channels, target: 0)
        #expect(zero.map(\.requested) == [0, 0])
        let silence = [VolumeChannel(element: 1, value: 0), .init(element: 2, value: 0)]
        memory.observe(deviceID: 7, channels: silence)
        let raised = try memory.changes(deviceID: 7, channels: silence, target: 0.5)
        #expect(raised.map(\.requested) == [0.5, 0.25])
        #expect(raised.map(\.previous) == [0, 0])
    }

    @Test func anotherOutputDoesNotInheritBalance() throws {
        var memory = VolumeBalanceMemory()
        memory.observe(deviceID: 7, channels: [.init(element: 1, value: 0.8), .init(element: 2, value: 0.4)])
        let changes = try memory.changes(
            deviceID: 8, channels: [.init(element: 1, value: 0), .init(element: 2, value: 0)], target: 0.5
        )
        #expect(changes.map(\.requested) == [0.5, 0.5])
    }

    @Test func freshNonzeroValuesReplaceTheRememberedRatio() throws {
        var memory = VolumeBalanceMemory()
        memory.observe(deviceID: 7, channels: [.init(element: 1, value: 0.8), .init(element: 2, value: 0.4)])
        memory.observe(deviceID: 7, channels: [.init(element: 1, value: 0.6), .init(element: 2, value: 0.6)])
        let changes = try memory.changes(
            deviceID: 7, channels: [.init(element: 1, value: 0), .init(element: 2, value: 0)], target: 0.5
        )
        #expect(changes.map(\.requested) == [0.5, 0.5])
    }
}
