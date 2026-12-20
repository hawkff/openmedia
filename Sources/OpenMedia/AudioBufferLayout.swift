import CoreAudio

enum AudioBufferLayout {
    static func isStereoPair(_ elements: [UInt32]) -> Bool {
        elements.count == 2 && elements[0] != elements[1] && elements.allSatisfy { (1 ... 2).contains($0) }
    }

    static func channelCount(_ memory: UnsafeMutableRawPointer, bytes: Int) throws -> Int {
        guard let offset = MemoryLayout<AudioBufferList>.offset(of: \.mBuffers),
              bytes >= offset
        else { throw AudioFailure.invalidProperty }
        let count = Int(memory.load(as: UInt32.self))
        guard count <= (bytes - offset) / MemoryLayout<AudioBuffer>.stride else {
            throw AudioFailure.invalidProperty
        }
        if count == 0 {
            return 0
        }
        let list = UnsafeMutableAudioBufferListPointer(memory.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}
