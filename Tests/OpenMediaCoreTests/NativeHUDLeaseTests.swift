import OpenMediaCore
import Testing

struct NativeHUDLeaseTests {
    @Test func busyStateIsNeverStolenOrRestored() throws {
        for initial in [UInt64(1), 7] {
            let driver = LeaseDriver(value: initial)
            let lease = driver.lease()
            #expect(throws: NativeHUDLeaseError.busy) { try lease.acquire() }
            #expect(!lease.isActive)
            try lease.release()
            #expect(driver.value == initial)
            #expect(driver.writes.isEmpty)
        }
    }

    @Test func successfulLeaseRestoresZeroOnce() throws {
        let driver = LeaseDriver()
        let lease = driver.lease()
        try lease.acquire()
        #expect(lease.isActive)
        #expect(driver.writes == [1])
        #expect(throws: NativeHUDLeaseError.alreadyAcquired) { try lease.acquire() }
        #expect(try lease.check())
        try lease.release()
        try lease.release()
        #expect(!lease.isActive)
        #expect(driver.writes == [1, 0])
    }

    @Test func successfulWriteWithoutReadbackDoesNotAnnounceReadiness() throws {
        var writes = [UInt64]()
        let lease = NativeHUDLease(read: { 0 }, write: { writes.append($0) })
        #expect(throws: NativeHUDLeaseError.unchanged) { try lease.acquire() }
        #expect(!lease.isActive)
        try lease.release()
        #expect(writes == [1])
    }

    @Test func ignoredRestorationWriteDoesNotCountAsRelease() throws {
        var value: UInt64 = 0
        let lease = NativeHUDLease(read: { value }, write: { value = max(value, $0) })
        try lease.acquire()
        #expect(throws: NativeHUDLeaseError.unchanged) { try lease.release() }
        #expect(lease.isActive)
    }

    @Test func changedStateIsNotClobberedOrReasserted() throws {
        for replacement in [UInt64(0), 9] {
            let driver = LeaseDriver()
            let lease = driver.lease()
            try lease.acquire()
            driver.value = replacement
            #expect(try !lease.check())
            // Even another writer subsequently returning to 1 does not revive our ownership.
            driver.value = 1
            try lease.release()
            #expect(driver.value == 1)
            #expect(driver.writes == [1])
        }
    }

    @Test func releaseChecksCurrentStateWithoutPolling() throws {
        let driver = LeaseDriver()
        let lease = driver.lease()
        try lease.acquire()
        driver.value = 8
        try lease.release()
        #expect(driver.value == 8)
        #expect(driver.writes == [1])
    }

    @Test func unavailableReadAndFailedAcquisitionNeverOwnState() throws {
        let driver = LeaseDriver()
        let lease = driver.lease()
        driver.failRead = true
        #expect(throws: LeaseDriver.Failure.unavailable) { try lease.acquire() }
        #expect(!lease.isActive)
        #expect(driver.writes.isEmpty)
        driver.failRead = false
        driver.failWrite = true
        #expect(throws: LeaseDriver.Failure.unavailable) { try lease.acquire() }
        #expect(!lease.isActive)
        try lease.release()
        #expect(driver.value == 0)
        #expect(driver.writes == [1])
    }

    @Test func failedRestorationRemainsAvailableForExplicitCleanup() throws {
        let driver = LeaseDriver()
        let lease = driver.lease()
        try lease.acquire()
        driver.failWrite = true
        #expect(throws: LeaseDriver.Failure.unavailable) { try lease.release() }
        #expect(lease.isActive)
        driver.failWrite = false
        try lease.release()
        #expect(!lease.isActive)
        #expect(driver.value == 0)
        #expect(driver.writes == [1, 0, 0])
    }

    @Test func failedAcquisitionThatChangedStateStillRestores() throws {
        var value: UInt64 = 0
        var failOnce = true
        let lease = NativeHUDLease(read: { value }, write: { requested in
            value = requested
            if failOnce {
                failOnce = false
                throw LeaseDriver.Failure.unavailable
            }
        })
        #expect(throws: LeaseDriver.Failure.unavailable) { try lease.acquire() }
        #expect(value == 1)
        #expect(!lease.isActive)
        try lease.release()
        #expect(value == 0)
    }

    @Test func failedMonitoringReadDoesNotDiscardRestoration() throws {
        let driver = LeaseDriver()
        let lease = driver.lease()
        try lease.acquire()
        driver.failRead = true
        #expect(throws: LeaseDriver.Failure.unavailable) { try lease.check() }
        driver.failRead = false
        try lease.release()
        #expect(driver.value == 0)
    }
}

private final class LeaseDriver {
    enum Failure: Error, Equatable { case unavailable }
    var value: UInt64
    var writes: [UInt64] = []
    var failRead = false
    var failWrite = false

    init(value: UInt64 = 0) {
        self.value = value
    }

    func lease() -> NativeHUDLease {
        NativeHUDLease(read: {
            if self.failRead {
                throw Failure.unavailable
            }
            return self.value
        }, write: { value in
            self.writes.append(value)
            if self.failWrite {
                throw Failure.unavailable
            }
            self.value = value
        })
    }
}
