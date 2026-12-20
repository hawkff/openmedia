public struct VolumeBalanceMemory: Sendable {
    private var deviceID: UInt32?
    private var elements: [UInt32] = []
    private var nonzeroLevels: [VolumeChannel] = []

    public init() {}

    public mutating func observe(deviceID: UInt32, channels: [VolumeChannel]) {
        let elements = channels.map(\.element)
        if self.deviceID != deviceID || self.elements != elements {
            self.deviceID = deviceID
            self.elements = elements
            nonzeroLevels = []
        }
        let valid = channels.allSatisfy { $0.value.isFinite && (0 ... 1).contains($0.value) }
        if valid, (channels.map(\.value).max() ?? 0) > 0 {
            nonzeroLevels = channels
        }
    }

    public mutating func changes(
        deviceID: UInt32, channels: [VolumeChannel], target: Double
    ) throws -> [VolumeChange] {
        let current = try VolumeMath.changes(for: channels, target: target)
        observe(deviceID: deviceID, channels: channels)
        guard channels.allSatisfy({ $0.value == 0 }), !nonzeroLevels.isEmpty else { return current }
        let scaled = try VolumeMath.changes(for: nonzeroLevels, target: target)
        return zip(current, scaled).map {
            VolumeChange(element: $0.element, previous: $0.previous, requested: $1.requested)
        }
    }
}
