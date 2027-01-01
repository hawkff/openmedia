public struct VolumeChannel: Equatable, Sendable {
    public let element: UInt32
    public let value: Double

    public init(element: UInt32, value: Double) {
        self.element = element
        self.value = value
    }
}

public struct AudioSnapshot: Equatable, Sendable {
    public enum Transport: Equatable, Sendable {
        case bluetooth(modelUID: String?)
        case other
    }

    public let deviceID: UInt32
    public let deviceName: String
    public let transport: Transport
    public let channels: [VolumeChannel]
    public let canSetVolume: Bool
    public let isMuted: Bool?
    public let canSetMute: Bool

    public init(
        deviceID: UInt32, deviceName: String, transport: Transport = .other, channels: [VolumeChannel],
        canSetVolume: Bool, isMuted: Bool?, canSetMute: Bool
    ) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.transport = transport
        self.channels = channels
        self.canSetVolume = canSetVolume
        self.isMuted = isMuted
        self.canSetMute = canSetMute
    }

    public var volume: Double? {
        guard !channels.isEmpty,
              channels.allSatisfy({ $0.value.isFinite && (0 ... 1).contains($0.value) })
        else { return nil }
        return channels.map(\.value).max()
    }

    public var percentage: Int? {
        volume.map { Int(($0 * 100).rounded()) }
    }

    public var symbol: String {
        Self.volumeSymbol(isMuted == true ? 0 : volume)
    }

    public static func volumeSymbol(_ volume: Double?) -> String {
        guard let volume, volume.isFinite else { return "speaker.fill" }
        if volume <= 0 { return "speaker.slash.fill" }
        if volume < 0.34 {
            return "speaker.wave.1.fill"
        }
        if volume < 0.67 {
            return "speaker.wave.2.fill"
        }
        return "speaker.wave.3.fill"
    }

    public static let preview = AudioSnapshot(
        deviceID: 0, deviceName: "Preview", channels: [.init(element: 0, value: 0.5)],
        canSetVolume: false, isMuted: false, canSetMute: false
    )
}
