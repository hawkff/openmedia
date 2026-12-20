#if os(macOS)
    import CNotify
#endif

public enum NativeHUDLeaseError: Error, Equatable {
    case busy
    case alreadyAcquired
    case unchanged
    case notAuthorized
    case notificationFailure(UInt32)
}

/// Shared notification state has no compare-and-swap or owner identity; this lease is best-effort, not atomic.
public final class NativeHUDLease {
    public private(set) var isActive = false
    private var needsRestoration = false
    private let read: () throws -> UInt64
    private let write: (UInt64) throws -> Void

    public init(read: @escaping () throws -> UInt64, write: @escaping (UInt64) throws -> Void) {
        self.read = read
        self.write = write
    }

    public func acquire() throws {
        guard !needsRestoration else { throw NativeHUDLeaseError.alreadyAcquired }
        guard try read() == 0 else { throw NativeHUDLeaseError.busy }
        needsRestoration = true
        try write(1)
        guard try read() == 1 else {
            needsRestoration = false
            throw NativeHUDLeaseError.unchanged
        }
        isActive = true
    }

    @discardableResult
    public func check() throws -> Bool {
        guard isActive else { return false }
        if try read() != 1 {
            isActive = false
            needsRestoration = false
        }
        return isActive
    }

    public func release() throws {
        guard needsRestoration else { return }
        // Never overwrite an observed change, and never reassert suppression after losing the lease.
        if try read() == 1 {
            try write(0)
            guard try read() != 1 else { throw NativeHUDLeaseError.unchanged }
        }
        isActive = false
        needsRestoration = false
    }
}

#if os(macOS)
    /// A single registration is retained for the entire lease, including its final conditional restoration.
    public final class NativeHUDNotificationState {
        public static let channel = "com.apple.GameOverlayUI.dashboardControlsVisibilityChanged"
        private let token: Int32

        public init(name: String = NativeHUDNotificationState.channel) throws {
            var registered: Int32 = 0
            try Self.validate(notify_register_check(name, &registered))
            token = registered
        }

        deinit {
            _ = notify_cancel(token)
        }

        public func read() throws -> UInt64 {
            var value: UInt64 = 0
            try Self.validate(notify_get_state(token, &value))
            return value
        }

        public func write(_ value: UInt64) throws {
            try Self.validate(notify_set_state(token, value))
        }

        private static func validate(_ status: UInt32) throws {
            if status == NOTIFY_STATUS_NOT_AUTHORIZED {
                throw NativeHUDLeaseError.notAuthorized
            }
            guard status == NOTIFY_STATUS_OK else {
                throw NativeHUDLeaseError.notificationFailure(status)
            }
        }
    }
#endif
