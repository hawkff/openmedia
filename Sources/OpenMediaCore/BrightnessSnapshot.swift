public struct DisplayIdentity: Hashable, Sendable {
    public let displayID: UInt32
    public let uuid: String

    public init(displayID: UInt32, uuid: String) {
        self.displayID = displayID
        self.uuid = uuid
    }
}

public struct DisplayTarget: Identifiable, Equatable, Sendable {
    public let id: DisplayIdentity
    public let name: String

    public init(id: DisplayIdentity, name: String) {
        self.id = id
        self.name = name
    }
}

public struct BrightnessSnapshot: Equatable, Sendable {
    public let target: DisplayTarget
    public let value: Double

    public init(target: DisplayTarget, value: Double) {
        self.target = target
        self.value = value
    }

    public var percentage: Int? {
        guard value.isFinite, (0 ... 1).contains(value) else { return nil }
        return Int((value * 100).rounded())
    }

    public static let preview = BrightnessSnapshot(
        target: .init(id: .init(displayID: 0, uuid: "preview"), name: "Preview display"),
        value: 0.5
    )
}
