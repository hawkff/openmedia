import Foundation
import OpenMediaCore

@MainActor
protocol AudioBackend: AnyObject {
    func start(onChange: @escaping @MainActor () -> Void) throws
    func read() throws -> AudioSnapshot
    func setVolume(_ value: Double, expectedDevice: UInt32) throws
    func setMuted(_ muted: Bool, expectedDevice: UInt32) throws
    func stop()
}

enum AudioFailure: LocalizedError {
    case noOutput
    case outputChanged
    case unsupported
    case invalidProperty
    case status(String, Int32)

    var errorDescription: String? {
        switch self {
        case .noOutput: "No audio output is connected."
        case .outputChanged: "The audio output changed. Review the current output and try again."
        case .unsupported: "This output does not offer a writable volume control. Use its device controls."
        case .invalidProperty: "The audio device returned an invalid property."
        case let .status(operation, code): "Core Audio could not \(operation) (\(code))."
        }
    }
}
