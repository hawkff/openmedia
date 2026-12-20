import Darwin
import Foundation
import OpenMediaCore

private func emit(_ line: String) -> Bool {
    let bytes = Array((line + "\n").utf8)
    return bytes.withUnsafeBytes { write(STDOUT_FILENO, $0.baseAddress, $0.count) == $0.count }
}

private func channel() -> String? {
    let arguments = Array(CommandLine.arguments.dropFirst())
    #if DEBUG
        if arguments.count == 2, arguments[0] == "--test-channel" {
            let name = arguments[1]
            let prefix = "dev.openmedia.hud.test."
            let suffix = name.dropFirst(prefix.count)
            guard name.hasPrefix(prefix), !suffix.isEmpty, suffix.count <= 80,
                  suffix.utf8.allSatisfy({ (48 ... 57).contains($0) || (65 ... 90).contains($0) || (97 ... 122).contains($0) || $0 == 45 })
            else { return nil }
            return name
        }
    #endif
    let version = ProcessInfo.processInfo.operatingSystemVersion
    guard arguments.isEmpty, version.majorVersion == 27, version.minorVersion == 2 else { return nil }
    return NativeHUDNotificationState.channel
}

private func run() -> Int32 {
    guard let name = channel() else {
        _ = emit("ERROR unsupported")
        return 1
    }
    let state: NativeHUDNotificationState
    let lease: NativeHUDLease
    do {
        state = try NativeHUDNotificationState(name: name)
        lease = NativeHUDLease(read: state.read, write: state.write)
    } catch NativeHUDLeaseError.notAuthorized {
        _ = emit("ERROR denied")
        return 1
    } catch {
        _ = emit("ERROR unavailable")
        return 1
    }
    defer {
        do {
            try lease.release()
            _ = emit("RELEASED")
        } catch {
            _ = emit("ERROR restore")
        }
    }
    do {
        try lease.acquire()
    } catch NativeHUDLeaseError.unchanged {
        _ = emit("ERROR unchanged")
        return 1
    } catch NativeHUDLeaseError.notAuthorized {
        _ = emit("ERROR denied")
        return 1
    } catch NativeHUDLeaseError.busy {
        _ = emit("ERROR busy")
        return 1
    } catch {
        _ = emit("ERROR unavailable")
        return 1
    }
    guard emit("READY") else { return 1 }
    return watch(lease)
}

private func watch(_ lease: NativeHUDLease) -> Int32 {
    var lastHeartbeat = ProcessInfo.processInfo.systemUptime
    var bytes = [UInt8](repeating: 0, count: 256)
    while ProcessInfo.processInfo.systemUptime - lastHeartbeat < 2.0 {
        do {
            guard try lease.check() else {
                _ = emit("LOST")
                return 0
            }
        } catch {
            _ = emit("ERROR unavailable")
            return 1
        }
        var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN | POLLHUP), revents: 0)
        let result = poll(&descriptor, 1, 100)
        if result < 0, errno != EINTR {
            return 1
        }
        if result > 0 {
            let count = bytes.withUnsafeMutableBytes { read(STDIN_FILENO, $0.baseAddress, $0.count) }
            if count == 0 {
                return 0
            }
            if count < 0 {
                if errno == EINTR {
                    continue
                }
                return 1
            }
            guard bytes.prefix(count).allSatisfy({ $0 == 72 || $0 == 10 }) else { return 1 }
            lastHeartbeat = ProcessInfo.processInfo.systemUptime
        }
    }
    return 0
}

// A closed parent stdout must still run conditional restoration rather than terminate via SIGPIPE.
signal(SIGPIPE, SIG_IGN)
exit(run())
