import Combine
import Darwin
import Foundation
import OpenMediaCore

enum NativeHUDGuardEvent: Sendable {
    case output(Data)
    case eof
    case exited
}

@MainActor
protocol NativeHUDGuardRunning: AnyObject {
    func launch(_ receive: @escaping @MainActor @Sendable (NativeHUDGuardEvent) -> Void) throws
    func heartbeat() throws
    func closeInput()
}

@MainActor
final class NativeHUDGuardProcess: NativeHUDGuardRunning {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()

    convenience init() {
        var helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/OpenMediaHUDGuard")
        #if DEBUG
            if !FileManager.default.isExecutableFile(atPath: helper.path), let executable = Bundle.main.executableURL {
                helper = executable.deletingLastPathComponent().appendingPathComponent("OpenMediaHUDGuard")
            }
        #endif
        self.init(executable: helper, arguments: [])
    }

    init(executable: URL, arguments: [String]) {
        process.executableURL = executable
        process.arguments = arguments
    }

    func launch(_ receive: @escaping @MainActor @Sendable (NativeHUDGuardEvent) -> Void) throws {
        guard let helper = process.executableURL, FileManager.default.isExecutableFile(atPath: helper.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let descriptor = input.fileHandleForWriting.fileDescriptor
        guard fcntl(descriptor, F_SETNOSIGPIPE, 1) != -1,
              fcntl(descriptor, F_SETFL, O_NONBLOCK) != -1
        else { throw POSIXError(.EIO) }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in
            Task { @MainActor in receive(.exited) }
        }
        try process.run()
        let reader = output.fileHandleForReading
        Task.detached {
            // A live helper keeps stdout open. Deliver short replies without waiting for a full buffer or EOF.
            var buffer = [UInt8](repeating: 0, count: 256)
            while true {
                let count = buffer.withUnsafeMutableBytes { Darwin.read(reader.fileDescriptor, $0.baseAddress, $0.count) }
                if count < 0, errno == EINTR {
                    continue
                }
                guard count > 0 else { break }
                await receive(.output(Data(buffer.prefix(count))))
            }
            await receive(.eof)
        }
    }

    func heartbeat() throws {
        try input.fileHandleForWriting.write(contentsOf: Data("H\n".utf8))
    }

    func closeInput() {
        try? input.fileHandleForWriting.close()
    }
}

@MainActor
final class NativeHUDController: ObservableObject {
    @Published private(set) var isActive = false
    @Published private(set) var restorationRequired = false
    @Published private(set) var statusMessage = "System HUDs unchanged."
    var didChange: (() -> Void)?

    private static let recoveryKey = "nativeHUDRestorationPending"
    private let recoveryDefaults: UserDefaults?
    private let supported: () -> Bool
    private let makeProcess: () throws -> any NativeHUDGuardRunning
    private let restore: () throws -> Void
    private var process: (any NativeHUDGuardRunning)?
    private var heartbeatTask: Task<Void, Never>?
    private var generation = 0
    private var enabled = false
    private var pendingStart = false
    private var stopping = false
    private var acknowledged = false
    private var released = false
    private var eof = false
    private var exited = false
    private var buffer = Data()

    init(
        supported: @escaping () -> Bool,
        makeProcess: @escaping () throws -> any NativeHUDGuardRunning,
        restore: @escaping () throws -> Void,
        recoveryDefaults: UserDefaults? = nil,
        recoveryReadback: (() -> Bool)? = nil
    ) {
        self.supported = supported
        self.makeProcess = makeProcess
        self.restore = restore
        self.recoveryDefaults = recoveryDefaults
        restorationRequired = recoveryDefaults?.bool(forKey: Self.recoveryKey) ?? false
        // The marker is only set on a supported version. Elsewhere an update and its restart have reset the shared state.
        if restorationRequired, !supported() || recoveryReadback?() == true {
            restorationRequired = false
            recoveryDefaults?.set(false, forKey: Self.recoveryKey)
        }
        if restorationRequired {
            publishRestorationWarning()
        }
    }

    func setEnabled(_ enabled: Bool) {
        guard self.enabled != enabled else { return }
        self.enabled = enabled
        if enabled {
            requestStart()
        } else {
            pendingStart = false
            shutDown("Experimental suppression disabled.")
        }
    }

    func retry() {
        guard enabled else { return }
        requestStart()
    }

    @discardableResult
    func restoreNativeIndicators() -> Bool {
        guard restorationRequired, process == nil else { return false }
        guard supported() else {
            publish(false, "Recovery requires macOS 27.2.x; native state was not changed.")
            return false
        }
        do {
            try restore()
            restorationRequired = false
            recoveryDefaults?.set(false, forKey: Self.recoveryKey)
            enabled = false
            pendingStart = false
            publish(false, "Recovery operation completed; replacement is disabled. Other overlays may still hide native indicators.")
            return true
        } catch {
            publishRestorationWarning()
            return false
        }
    }

    func stop() {
        enabled = false
        pendingStart = false
        shutDown("Experimental suppression disabled.")
    }

    private func requestStart() {
        guard !restorationRequired else {
            publishRestorationWarning()
            return
        }
        if process != nil {
            pendingStart = true
            shutDown("Waiting for the previous HUD guard to release…")
        } else {
            start()
        }
    }

    private func start() {
        guard enabled else { return }
        guard supported() else {
            publish(false, "Experimental suppression requires macOS 27.2.x.")
            return
        }
        generation += 1
        let current = generation
        stopping = false
        acknowledged = false
        released = false
        eof = false
        exited = false
        buffer.removeAll(keepingCapacity: true)
        do {
            let child = try makeProcess()
            process = child
            try child.launch { [weak self] event in
                self?.receive(event, generation: current)
            }
            publish(false, "Waiting for the experimental HUD guard…")
            startHeartbeat(generation: current)
        } catch {
            process?.closeInput()
            process = nil
            publish(false, "The HUD guard is missing or could not launch. Retry to try again.")
        }
    }

    private func startHeartbeat(generation current: Int) {
        let started = ProcessInfo.processInfo.systemUptime
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, generation == current, !stopping else { return }
                if !acknowledged, ProcessInfo.processInfo.systemUptime - started >= 3 {
                    shutDown("The HUD guard did not become ready. Retry to try again.")
                    return
                }
                do {
                    try process?.heartbeat()
                    try await Task.sleep(nanoseconds: 500_000_000)
                } catch {
                    guard !Task.isCancelled else { return }
                    shutDown("The HUD guard connection failed. Retry to try again.")
                    return
                }
            }
        }
    }

    private func receive(_ event: NativeHUDGuardEvent, generation current: Int) {
        guard current == generation, process != nil else { return }
        switch event {
        case let .output(data):
            guard buffer.count + data.count <= 1024 else {
                shutDown("Invalid HUD guard response. Retry to try again.")
                return
            }
            buffer.append(data)
            while let newline = buffer.firstIndex(of: 10) {
                guard let line = String(bytes: buffer[..<newline], encoding: .utf8) else {
                    shutDown("Invalid HUD guard response. Retry to try again.")
                    return
                }
                buffer.removeSubrange(...newline)
                handle(line)
            }
            if buffer.count > 128 {
                shutDown("Invalid HUD guard response. Retry to try again.")
            }
        case .eof:
            eof = true
            if !stopping {
                shutDown("The HUD guard disconnected. Retry to try again.")
            }
            finishIfEnded()
        case .exited:
            exited = true
            if !stopping {
                shutDown("The HUD guard stopped. Retry to try again.")
            }
            finishIfEnded()
        }
    }

    private func handle(_ line: String) {
        switch line {
        case "READY" where !acknowledged:
            acknowledgeReady()
        case "RELEASED":
            released = true
            recoveryDefaults?.set(false, forKey: Self.recoveryKey)
            if !stopping {
                shutDown("The HUD guard released suppression. Retry to try again.")
            }
        case "LOST":
            released = true
            recoveryDefaults?.set(false, forKey: Self.recoveryKey)
            shutDown("Shared HUD state changed; suppression stopped. Retry to try again.")
        default:
            handleFailure(line)
        }
    }

    private func acknowledgeReady() {
        acknowledged = true
        recoveryDefaults?.set(true, forKey: Self.recoveryKey)
        if enabled, !stopping, !exited, !eof {
            publish(true, "The guard is running. This does not confirm that macOS hid its indicators.")
        }
    }

    private func shutDown(_ message: String) {
        stopping = true
        heartbeatTask?.cancel()
        heartbeatTask = nil
        process?.closeInput()
        if restorationRequired {
            publishRestorationWarning()
        } else {
            publish(false, message)
        }
    }

    private func finishIfEnded() {
        guard eof, exited else { return }
        process = nil
        buffer.removeAll(keepingCapacity: true)
        if acknowledged, !released {
            do {
                try restore()
                recoveryDefaults?.set(false, forKey: Self.recoveryKey)
            } catch {
                restorationRequired = true
                recoveryDefaults?.set(true, forKey: Self.recoveryKey)
                publishRestorationWarning()
            }
        }
        let restart = pendingStart && !restorationRequired
        pendingStart = false
        if restart {
            start()
        }
    }

    private func publishRestorationWarning() {
        publish(false, "Restoration is unconfirmed; indicators may still be hidden. Quit other overlays, then use Restore native indicators.")
    }

    private func publish(_ active: Bool, _ message: String) {
        isActive = active
        statusMessage = message
        didChange?()
    }
}

extension NativeHUDController {
    private func handleFailure(_ line: String) {
        switch line {
        case "ERROR busy":
            shutDown("Shared HUD state is already in use. Retry after the overlay closes.")
        case "ERROR unsupported":
            shutDown("Experimental suppression requires macOS 27.2.x.")
        case "ERROR denied":
            shutDown("macOS denied access to the shared HUD state. Accessibility access does not grant this permission.")
        case "ERROR unchanged":
            shutDown("macOS did not retain the requested HUD state. Native indicators are not replaced.")
        case "ERROR restore":
            // The helper can write successfully but fail its readback and cleanup before READY.
            if !acknowledged {
                restorationRequired = true
                recoveryDefaults?.set(true, forKey: Self.recoveryKey)
            }
            shutDown("Could not restore native indicators.")
        case "ERROR unavailable":
            shutDown("Native HUD state is unavailable or could not be restored. Retry to try again.")
        default:
            shutDown("Invalid HUD guard response. Retry to try again.")
        }
    }

    static var supportsCurrentOS: Bool {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return version.majorVersion == 27 && version.minorVersion == 2
    }

    convenience init(defaults: UserDefaults = .standard) {
        self.init(
            supported: { Self.supportsCurrentOS },
            makeProcess: { NativeHUDGuardProcess() },
            restore: {
                let state = try NativeHUDNotificationState()
                // Automatic fallback requires READY. Earlier cleanup failures need explicit recovery.
                if try state.read() == 1 {
                    try state.write(0)
                    guard try state.read() != 1 else { throw NativeHUDLeaseError.unchanged }
                }
            },
            recoveryDefaults: defaults,
            recoveryReadback: { (try? NativeHUDNotificationState().read()) == 0 }
        )
    }
}
