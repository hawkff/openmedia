import AppKit
import Darwin
import OpenMediaCore

@MainActor
protocol NativeBrightnessAPI {
    func canChange(_ display: UInt32) -> Bool
    func get(_ display: UInt32) throws -> Float
    func set(_ display: UInt32, value: Float) throws
}

@MainActor
final class NativeBrightnessBackend: BrightnessBackend {
    private let enumerate: @MainActor () -> [DisplayTarget]
    private let makeAPI: @MainActor () throws -> any NativeBrightnessAPI
    private lazy var api = Result { try makeAPI() }

    init(
        enumerate: @escaping @MainActor () -> [DisplayTarget] = NativeBrightnessBackend.connectedDisplays,
        makeAPI: @escaping @MainActor () throws -> any NativeBrightnessAPI = { try DisplayServicesAPI() }
    ) {
        self.enumerate = enumerate
        self.makeAPI = makeAPI
    }

    func displays() -> [DisplayTarget] {
        enumerate()
    }

    func read(_ target: DisplayTarget) throws -> BrightnessSnapshot {
        try validate(target.id)
        let service = try api.get()
        let value = try readableValue(target.id.displayID, service: service)
        try validate(target.id)
        return BrightnessSnapshot(target: target, value: Double(value))
    }

    func setBrightness(_ value: Double, expectedDisplay: DisplayIdentity) throws {
        guard value.isFinite else { throw BrightnessError.invalidInput }
        try validate(expectedDisplay)
        let service = try api.get()
        _ = try readableValue(expectedDisplay.displayID, service: service)
        try validate(expectedDisplay)
        try service.set(expectedDisplay.displayID, value: Float(min(1, max(0, value))))
    }

    private func readableValue(_ display: UInt32, service: any NativeBrightnessAPI) throws -> Float {
        guard service.canChange(display) else { throw BrightnessError.unsupported }
        let value = try service.get(display)
        guard value.isFinite, (0 ... 1).contains(value) else { throw BrightnessError.invalidReading }
        return value
    }

    private func validate(_ identity: DisplayIdentity) throws {
        guard enumerate().contains(where: { $0.id == identity }) else {
            throw BrightnessError.displayChanged
        }
    }

    static var supportsCurrentOS: Bool { supportsOSVersion(ProcessInfo.processInfo.operatingSystemVersion) }

    static func supportsOSVersion(_ version: OperatingSystemVersion) -> Bool {
        version.majorVersion == 27 && version.minorVersion >= 2
    }

    static func connectedDisplays() -> [DisplayTarget] {
        NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return nil
            }
            let display = number.uint32Value
            guard CGDisplayIsOnline(display) != 0,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(),
                  let text = CFUUIDCreateString(nil, uuid)
            else { return nil }
            return DisplayTarget(id: .init(displayID: display, uuid: text as String), name: screen.localizedName)
        }
    }
}

// shortcut: these private C signatures are verified on macOS 27.2 and 27.3; reverify on each major release.
private final class DisplayServicesAPI: NativeBrightnessAPI {
    private typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (UInt32, Float) -> Int32
    private typealias CanChange = @convention(c) (UInt32) -> Bool

    private let library: BrightnessLibrary
    private let getBrightness: Get
    private let setBrightness: Set
    private let canChangeBrightness: CanChange

    init() throws {
        guard NativeBrightnessBackend.supportsCurrentOS else {
            throw BrightnessError.unavailable
        }
        let library = try BrightnessLibrary()
        guard let get = dlsym(library.pointer, "DisplayServicesGetBrightness"),
              let set = dlsym(library.pointer, "DisplayServicesSetBrightness"),
              let canChange = dlsym(library.pointer, "DisplayServicesCanChangeBrightness")
        else { throw BrightnessError.unavailable }
        self.library = library
        getBrightness = unsafeBitCast(get, to: Get.self)
        setBrightness = unsafeBitCast(set, to: Set.self)
        canChangeBrightness = unsafeBitCast(canChange, to: CanChange.self)
    }

    func canChange(_ display: UInt32) -> Bool {
        canChangeBrightness(display)
    }

    func get(_ display: UInt32) throws -> Float {
        var value: Float = .nan
        let status = getBrightness(display, &value)
        guard status == 0 else { throw BrightnessError.readFailed(status) }
        return value
    }

    func set(_ display: UInt32, value: Float) throws {
        guard value.isFinite, (0 ... 1).contains(value) else { throw BrightnessError.invalidInput }
        let status = setBrightness(display, value)
        guard status == 0 else { throw BrightnessError.writeFailed(status) }
    }
}

private final class BrightnessLibrary {
    let pointer: UnsafeMutableRawPointer

    init() throws {
        guard let pointer = dlopen(
            "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
            RTLD_LAZY | RTLD_LOCAL
        ) else { throw BrightnessError.unavailable }
        self.pointer = pointer
    }

    deinit {
        dlclose(pointer)
    }
}
