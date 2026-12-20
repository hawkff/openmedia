import AppKit
@testable import OpenMedia
import OpenMediaCore
import Testing

@Suite(.serialized) @MainActor
struct BrightnessBackendTests {
    private let target = DisplayTarget(id: .init(displayID: 7, uuid: "first"), name: "Test display")

    @Test func unverifiedOSVersionsStayDisabled() {
        for (major, minor, allowed) in [(13, 0, false), (27, 1, false), (27, 2, true), (27, 3, false), (28, 0, false)] {
            let version = OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 1)
            #expect(NativeBrightnessBackend.supportsOSVersion(version) == allowed)
        }
    }

    @Test func loadingIsLazyAndFailureIsCached() {
        var loads = 0
        let backend = NativeBrightnessBackend(enumerate: { [target] }, makeAPI: {
            loads += 1
            throw BrightnessError.unavailable
        })
        #expect(backend.displays() == [target])
        #expect(loads == 0)
        #expect(throws: BrightnessError.unavailable) { try backend.read(target) }
        #expect(throws: BrightnessError.unavailable) { try backend.read(target) }
        #expect(loads == 1)
    }

    @Test func requiresCapabilityAndValidReadBeforeWriting() {
        let api = StubNativeBrightness()
        let backend = NativeBrightnessBackend(enumerate: { [target] }, makeAPI: { api })
        api.capable = false
        #expect(throws: BrightnessError.unsupported) { try backend.setBrightness(0.7, expectedDisplay: target.id) }
        #expect(api.reads == 0)
        api.capable = true
        for invalid in [Float.nan, .infinity, -0.1, 1.1] {
            api.value = invalid
            #expect(throws: BrightnessError.invalidReading) { try backend.setBrightness(0.7, expectedDisplay: target.id) }
        }
        api.readError = .readFailed(1000)
        #expect(throws: BrightnessError.readFailed(1000)) { try backend.setBrightness(0.7, expectedDisplay: target.id) }
        #expect(api.writes.isEmpty)
    }

    @Test func finiteWritesAreBoundedAndUseAbsoluteValues() throws {
        let api = StubNativeBrightness()
        let backend = NativeBrightnessBackend(enumerate: { [target] }, makeAPI: { api })
        #expect(throws: BrightnessError.invalidInput) { try backend.setBrightness(.nan, expectedDisplay: target.id) }
        #expect(api.reads == 0)
        try backend.setBrightness(-1, expectedDisplay: target.id)
        try backend.setBrightness(2, expectedDisplay: target.id)
        try backend.setBrightness(0.7, expectedDisplay: target.id)
        #expect(api.writes == [0, 1, 0.7])
        api.writeError = .writeFailed(1000)
        #expect(throws: BrightnessError.writeFailed(1000)) { try backend.setBrightness(0.4, expectedDisplay: target.id) }
    }

    @Test func identityIsCheckedAgainAfterReading() {
        let api = StubNativeBrightness()
        var connected = [target]
        let backend = NativeBrightnessBackend(enumerate: { connected }, makeAPI: { api })
        api.onRead = {
            connected = [.init(id: .init(displayID: 7, uuid: "replacement"), name: "Replacement")]
        }
        #expect(throws: BrightnessError.displayChanged) { try backend.setBrightness(0.7, expectedDisplay: target.id) }
        #expect(api.writes.isEmpty)
        #expect(throws: BrightnessError.displayChanged) { try backend.read(target) }
    }

    @Test func nativeReadOnlyProbe() throws {
        _ = NSApplication.shared
        let backend = NativeBrightnessBackend()
        let targets = backend.displays()
        #expect(!targets.isEmpty)
        for target in targets {
            do {
                #expect(try backend.read(target).percentage != nil)
            } catch let error as BrightnessError {
                print("Native brightness read-only probe: \(error)")
            }
        }
    }
}

@MainActor
private final class StubNativeBrightness: NativeBrightnessAPI {
    var capable = true
    var value: Float = 0.4
    var reads = 0
    var writes: [Float] = []
    var readError: BrightnessError?
    var writeError: BrightnessError?
    var onRead: (() -> Void)?

    func canChange(_: UInt32) -> Bool {
        capable
    }

    func get(_: UInt32) throws -> Float {
        reads += 1
        if let readError {
            throw readError
        }
        onRead?()
        return value
    }

    func set(_: UInt32, value: Float) throws {
        if let writeError {
            throw writeError
        }
        writes.append(value)
    }
}
