import AppKit
@preconcurrency import CoreBluetooth
import HeadphoneBridge
import IOKit.ps

enum AlertDuration: String, Codable, CaseIterable {
    case short = "Short"
    case normal = "Normal"
    case long = "Long"

    var seconds: Double {
        switch self {
        case .short: 1.5
        case .normal: 3
        case .long: 5
        }
    }
}

struct AlertPreferences: Codable, Equatable {
    var enabled = true
    var connections = false
    var lowHeadphones = false
    var charging = false
    var lowBattery = false
    var headphoneThreshold = 20
    var batteryThreshold = 20
    var headphoneDuration = AlertDuration.normal
    var batteryDuration = AlertDuration.short

    var headphones: Bool { enabled && (connections || lowHeadphones) }
    var battery: Bool { enabled && (charging || lowBattery) }
}

struct BatteryReading: Equatable, Identifiable {
    let id: String
    let percent: Int

    var low: Bool { percent < 20 }
}

struct DeviceAlert: Equatable {
    let source: AlertSource
    let title: String
    let detail: String
    let symbol: String
    let levels: [BatteryReading]
    let duration: AlertDuration
    var showsComponents = false

    static func power(_ sample: BatterySample, low: Bool, duration: AlertDuration) -> Self {
        let state = sample.pluggedIn ? "Plugged in" : "On battery"
        return Self(
            source: .battery, title: low ? "Low battery" : state, detail: "Mac battery",
            symbol: sample.pluggedIn ? "powerplug.fill" : "laptopcomputer",
            levels: [BatteryReading(id: "Battery", percent: sample.percentage)], duration: duration
        )
    }

    static func headphones(_ device: Headset, connected: Bool, duration: AlertDuration) -> Self {
        Self(
            source: .headphones, title: device.name, detail: connected ? "Connected" : "Disconnected",
            symbol: device.symbol, levels: connected ? device.readings : [], duration: duration, showsComponents: true
        )
    }

    static func low(_ device: Headset, reading: BatteryReading, duration: AlertDuration) -> Self {
        Self(
            source: .headphones, title: device.name, detail: reading.id + " low", symbol: device.symbol,
            levels: [reading], duration: duration
        )
    }

    var announcement: String {
        let values = levels.map { "\($0.id) \($0.percent) percent" }
        return ([title, detail] + values).joined(separator: ", ")
    }
}

struct Headset: Sendable {
    let id: String
    let name: String
    let symbol: String
    var levels: [String: Int]

    var readings: [BatteryReading] {
        ["Left", "Right", "Case", "Battery"].compactMap { part in
            guard let percent = levels[part], (0 ... 100).contains(percent) else { return nil }
            return BatteryReading(id: part, percent: percent)
        }
    }

    static func connected() -> [Headset]? {
        OMConnectedHeadphones()?.compactMap { device in
            guard let id = device["id"] as? String, let name = device["name"] as? String,
                  let symbol = device["symbol"] as? String, let levels = device["levels"] as? [String: Int] else { return nil }
            return Headset(id: id, name: String(name.prefix(64)), symbol: symbol, levels: levels)
        }
    }
}

struct BatterySample: Sendable {
    let pluggedIn: Bool
    let percentage: Int

    static func read() -> Self? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let data = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  data[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let state = data[kIOPSPowerSourceStateKey] as? String, [kIOPSACPowerValue, kIOPSBatteryPowerValue].contains(state),
                  let current = data[kIOPSCurrentCapacityKey] as? Int, let capacity = data[kIOPSMaxCapacityKey] as? Int,
                  capacity > 0, (0 ... capacity).contains(current) else { continue }
            return Self(pluggedIn: state == kIOPSACPowerValue, percentage: Int((Double(current) / Double(capacity) * 100).rounded()))
        }
        return nil
    }
}

struct AlertTracker {
    private var battery: BatterySample?
    private var devices: [String: Headset]?

    mutating func power(_ next: BatterySample, settings: AlertPreferences) -> [DeviceAlert] {
        defer { battery = next }
        guard let battery, settings.battery else { return [] }
        var result = [DeviceAlert]()
        if settings.charging, battery.pluggedIn != next.pluggedIn {
            result.append(.power(next, low: false, duration: settings.batteryDuration))
        }
        if settings.lowBattery, !next.pluggedIn, battery.percentage > settings.batteryThreshold, next.percentage <= settings.batteryThreshold {
            result.append(.power(next, low: true, duration: settings.batteryDuration))
        }
        return result
    }

    mutating func headphones(_ connected: [Headset], settings: AlertPreferences) -> [DeviceAlert] {
        let old = devices
        var live = [String: Headset]()
        var result = [DeviceAlert]()
        for var device in connected where live[device.id] == nil {
            let previous = old?[device.id]
            let levels = device.readings
            if settings.connections, old != nil, previous == nil {
                result.append(.headphones(device, connected: true, duration: settings.headphoneDuration))
            }
            if settings.lowHeadphones, let previous {
                for reading in levels where reading.percent <= settings.headphoneThreshold {
                    if let last = previous.levels[reading.id], last > settings.headphoneThreshold {
                        result.append(.low(device, reading: reading, duration: settings.headphoneDuration))
                    }
                }
            }
            device.levels = previous?.levels ?? [:]
            for reading in levels { device.levels[reading.id] = reading.percent }
            live[device.id] = device
        }
        if settings.connections, let old {
            for device in old.values where live[device.id] == nil {
                result.append(.headphones(device, connected: false, duration: settings.headphoneDuration))
            }
        }
        devices = live
        return result
    }
}

@MainActor
final class DeviceAlerts: NSObject, ObservableObject, CBCentralManagerDelegate {
    @Published private(set) var access = CBManager.authorization
    private var manager: CBCentralManager?
    private var preferences = AlertPreferences()
    private var watch: Task<Void, Never>?
    private var delivery: Task<Void, Never>?
    private var queue = [DeviceAlert]()
    var present: ((DeviceAlert) -> Bool)?
    var preview: ((DeviceAlert) -> Void)?

    func refreshAccess() {
        access = CBManager.authorization
    }

    func requestAccess() {
        guard manager == nil else { return }
        manager = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    nonisolated func centralManagerDidUpdateState(_: CBCentralManager) {
        Task { @MainActor in access = CBManager.authorization }
    }

    func configure(_ next: AlertPreferences) {
        guard next != preferences else { return }
        var previous = preferences
        previous.headphoneDuration = next.headphoneDuration
        previous.batteryDuration = next.batteryDuration
        preferences = next
        guard previous != next else { return }
        stop()
        guard next.headphones || next.battery else { return }
        watch = Task { [weak self] in
            var tracker = AlertTracker()
            while !Task.isCancelled {
                guard let settings = self?.preferences else { return }
                let permission = CBManager.authorization
                self?.access = permission
                if next.battery, let sample = BatterySample.read() {
                    self?.enqueue(tracker.power(sample, settings: settings))
                }
                if next.headphones, permission == .allowedAlways {
                    let devices = await Task.detached(priority: .utility) { Headset.connected() }.value
                    guard !Task.isCancelled else { return }
                    if let devices { self?.enqueue(tracker.headphones(devices, settings: settings)) }
                }
                do { try await Task.sleep(for: .seconds(next.connections ? 4 : 15)) } catch { return }
            }
        }
    }

    private func enqueue(_ alerts: [DeviceAlert]) {
        guard !alerts.isEmpty else { return }
        queue.append(contentsOf: alerts.prefix(max(0, 8 - queue.count)))
        guard delivery == nil else { return }
        delivery = Task { [weak self] in
            while let self, let alert = queue.first, !Task.isCancelled {
                if present?(alert) != false { queue.removeFirst() }
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            }
            if !Task.isCancelled { self?.delivery = nil }
        }
    }

    func stop() {
        watch?.cancel()
        watch = nil
        delivery?.cancel()
        delivery = nil
        queue.removeAll()
    }
}
