import CoreAudio
@testable import OpenMedia
import Testing

@MainActor
struct LayoutTests {
    @Test func preferredPairMustFitStereoLayout() {
        #expect(AudioBufferLayout.isStereoPair([1, 2]))
        #expect(AudioBufferLayout.isStereoPair([2, 1]))
        #expect(!AudioBufferLayout.isStereoPair([1, 3]))
        #expect(!AudioBufferLayout.isStereoPair([0, 1]))
        #expect(!AudioBufferLayout.isStereoPair([1, 1]))
        #expect(!AudioBufferLayout.isStereoPair([1, 2, 3]))
    }

    @Test func stereoLayoutAndEmptyHeader() throws {
        let pointer = UnsafeMutablePointer<AudioBufferList>.allocate(capacity: 1)
        pointer.initialize(to: AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 0, mData: nil)
        ))
        defer {
            pointer.deinitialize(count: 1)
            pointer.deallocate()
        }
        let raw = UnsafeMutableRawPointer(pointer)
        #expect(try AudioBufferLayout.channelCount(raw, bytes: MemoryLayout<AudioBufferList>.size) == 2)
        pointer.pointee.mNumberBuffers = 0
        #expect(try AudioBufferLayout.channelCount(raw, bytes: 8) == 0)
    }

    @Test func truncatedOrOversizedBufferCountIsRejected() {
        let pointer = UnsafeMutablePointer<AudioBufferList>.allocate(capacity: 1)
        pointer.initialize(to: AudioBufferList(
            mNumberBuffers: 3,
            mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 0, mData: nil)
        ))
        defer {
            pointer.deinitialize(count: 1)
            pointer.deallocate()
        }
        let raw = UnsafeMutableRawPointer(pointer)
        #expect(throws: AudioFailure.self) { try AudioBufferLayout.channelCount(raw, bytes: 3) }
        #expect(throws: AudioFailure.self) {
            try AudioBufferLayout.channelCount(raw, bytes: MemoryLayout<AudioBufferList>.size)
        }
    }
}
