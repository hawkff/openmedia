import OpenMediaCore

struct AudioObservationKey: Equatable {
    let deviceID: UInt32
    let elements: [UInt32]
    let muteAvailable: Bool

    init(_ snapshot: AudioSnapshot, muteAvailable: Bool) {
        deviceID = snapshot.deviceID
        elements = snapshot.channels.map(\.element)
        self.muteAvailable = muteAvailable
    }
}
