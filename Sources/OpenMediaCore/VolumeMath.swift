public enum VolumeError: Error, Equatable, Sendable {
    case nonFinite
    case invalidChannels
    case rollbackFailed
}

public struct VolumeChange: Equatable, Sendable {
    public let element: UInt32
    public let previous: Double
    public let requested: Double
}

public enum VolumeMath {
    public static func bounded(_ value: Double) throws -> Double {
        guard value.isFinite else { throw VolumeError.nonFinite }
        return min(1, max(0, value))
    }

    public static func changes(
        for channels: [VolumeChannel], target: Double
    ) throws -> [VolumeChange] {
        let target = try bounded(target)
        guard !channels.isEmpty,
              Set(channels.map(\.element)).count == channels.count,
              channels.allSatisfy({ $0.value.isFinite && (0 ... 1).contains($0.value) })
        else { throw VolumeError.invalidChannels }
        let peak = channels.map(\.value).max() ?? 0
        return channels.map {
            VolumeChange(
                element: $0.element, previous: $0.value,
                requested: peak > 0 ? ($0.value / peak) * target : target
            )
        }
    }

    public static func apply(
        _ changes: [VolumeChange],
        validate: (_ element: UInt32) throws -> Void = { _ in },
        write: (_ element: UInt32, _ value: Double) throws -> Void
    ) throws {
        var attempted: [VolumeChange] = []
        do {
            for change in changes {
                try validate(change.element)
                // A failed driver write can still have changed a channel.
                attempted.append(change)
                try write(change.element, change.requested)
            }
        } catch {
            let original = error
            var rollbackFailed = false
            for change in attempted.reversed() {
                do {
                    try validate(change.element)
                    try write(change.element, change.previous)
                } catch {
                    rollbackFailed = true
                }
            }
            if rollbackFailed {
                throw VolumeError.rollbackFailed
            }
            throw original
        }
    }
}
