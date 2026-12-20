import Foundation
import OpenMediaCore

@MainActor
protocol BrightnessBackend {
    func displays() -> [DisplayTarget]
    func read(_ target: DisplayTarget) throws -> BrightnessSnapshot
    func setBrightness(_ value: Double, expectedDisplay: DisplayIdentity) throws
}

enum BrightnessError: LocalizedError, Equatable {
    case unavailable
    case displayChanged
    case unsupported
    case invalidInput
    case invalidReading
    case readFailed(Int32)
    case writeFailed(Int32)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            "Native brightness control is unavailable on this version of macOS."
        case .displayChanged:
            "The selected display changed or disconnected. Choose the display again."
        case .unsupported:
            "Native brightness control is unavailable for this display. Use its device controls."
        case .invalidInput:
            "Enter a finite brightness value."
        case .invalidReading:
            "The display returned an invalid brightness value. Refresh before retrying."
        case let .readFailed(status):
            "The display could not report its brightness (\(status))."
        case let .writeFailed(status):
            "The brightness change failed (\(status)). Refresh to read the current value."
        }
    }
}
