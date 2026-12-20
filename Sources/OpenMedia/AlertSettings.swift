import CoreBluetooth
import SwiftUI

struct AlertSettings: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var alerts: DeviceAlerts
    @State private var source = AlertSource.headphones

    var body: some View {
        Toggle("Show device alerts", isOn: $settings.alertPreferences.enabled)
        Section {
            VStack(spacing: 12) {
                Picker("Device", selection: $source) {
                    ForEach(AlertSource.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).accessibilityLabel("Device")
                AlertPreview(settings: settings, source: source, show: { alerts.preview?($0) }).id(source)
            }
            let design = Binding(get: { settings.alertDesigns[source] }, set: { settings.alertDesigns[source] = $0 })
            Picker("Battery indicator", selection: design.gauge) {
                ForEach(BatteryGauge.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            Toggle("Compact layout", isOn: design.compact)
        }
        Section {
            if source == .headphones {
                bluetoothAccess
                Toggle("Connection alerts", isOn: bluetooth($settings.alertPreferences.connections))
                    .disabled(bluetoothBlocked && !settings.alertPreferences.connections)
                Toggle("Low battery alert", isOn: bluetooth($settings.alertPreferences.lowHeadphones))
                    .disabled(bluetoothBlocked && !settings.alertPreferences.lowHeadphones)
                threshold($settings.alertPreferences.headphoneThreshold)
                duration($settings.alertPreferences.headphoneDuration)
            } else {
                Toggle("Charging alerts", isOn: $settings.alertPreferences.charging)
                Toggle("Low battery alert", isOn: $settings.alertPreferences.lowBattery)
                threshold($settings.alertPreferences.batteryThreshold)
                duration($settings.alertPreferences.batteryDuration)
            }
        } header: {
            Text("When to alert")
        } footer: {
            if !settings.alertPreferences.enabled {
                Text("Device alerts are off. You can still preview them.")
            } else if source == .headphones, bluetoothBlocked {
                Text("Bluetooth access is required for live alerts. Previews still work.")
            } else if source == .headphones {
                Text("Works with AirPods, Beats and other earbuds that report battery levels. Each earbud and the case get their own alert.")
            } else {
                Text("Charging alerts appear when you plug in or unplug your Mac.")
            }
        }
    }

    private var bluetoothBlocked: Bool { alerts.access == .denied || alerts.access == .restricted }

    private var bluetoothAccess: some View {
        LabeledContent("Bluetooth access") {
            switch alerts.access {
            case .allowedAlways: Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .notDetermined: Button("Request access…") { alerts.requestAccess() }
            case .denied:
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") {
                    Link("Open Bluetooth privacy settings", destination: url)
                }
            default: Text("Restricted")
            }
        }
        .onAppear { alerts.refreshAccess() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            alerts.refreshAccess()
        }
    }

    private func bluetooth(_ binding: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { binding.wrappedValue }, set: { enabled in
            if enabled, alerts.access == .notDetermined { alerts.requestAccess() }
            binding.wrappedValue = enabled
        })
    }

    private func threshold(_ value: Binding<Int>) -> some View {
        Picker("Low battery threshold", selection: value) {
            ForEach(Array(stride(from: 5, through: 50, by: 5)), id: \.self) { Text("\($0)%").tag($0) }
        }
    }

    private func duration(_ value: Binding<AlertDuration>) -> some View {
        Picker("Alert duration", selection: value) {
            ForEach(AlertDuration.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }
}

enum AlertExample: String {
    case connected = "Connected"
    case disconnected = "Disconnected"
    case plugged = "Plugged in"
    case unplugged = "Unplugged"
    case low = "Low battery"

    /// Sample percentages. Low is the reading a low battery sample shows, kept apart from the connected ones.
    static let levels: [String: Double] = ["Left": 74, "Right": 18, "Case": 100, "Battery": 74, "Low": 12]
    static let labels = ["Left": "Left earbud", "Right": "Right earbud", "Case": "Charging case", "Battery": "Mac battery"]

    /// A low alert never reads above its threshold, so its sample stops there.
    func sample(levels: [String: Double], source: AlertSource, settings: AlertPreferences) -> DeviceAlert {
        let percent = levels.mapValues { Int($0.rounded()) }
        if source == .battery {
            let level = self == .low ? min(percent["Low"] ?? 0, settings.batteryThreshold) : percent["Battery"] ?? 0
            return .power(BatterySample(pluggedIn: self == .plugged, percentage: level), low: self == .low, duration: settings.batteryDuration)
        }
        let device = Headset(id: "sample", name: "AirPods Pro", symbol: "airpodspro", levels: percent.filter { $0.key != "Battery" })
        if self == .low {
            let level = BatteryReading(id: "Left", percent: min(percent["Low"] ?? 0, settings.headphoneThreshold))
            return .low(device, reading: level, duration: settings.headphoneDuration)
        }
        return .headphones(device, connected: self == .connected, duration: settings.headphoneDuration)
    }
}

private struct AlertPreview: View {
    @ObservedObject var settings: AppSettings
    let source: AlertSource
    let show: (DeviceAlert) -> Void
    @State private var sampleIndex = 0
    @State private var levels = AlertExample.levels

    var body: some View {
        let options: [AlertExample] = source == .battery ? [.plugged, .unplugged, .low] : [.connected, .disconnected, .low]
        let example = options[sampleIndex]
        let sample = example.sample(levels: levels, source: source, settings: settings.alertPreferences)
        let housing = settings.hudStyle == .notch ? settings.hudScreen.screen?.cameraHousing : nil
        let threshold = source == .battery ? settings.alertPreferences.batteryThreshold : settings.alertPreferences.headphoneThreshold
        let limit = example == .low ? Double(max(1, threshold)) : 100
        VStack(spacing: 10) {
            let alert = DeviceAlertView(
                alert: sample, design: settings.alertDesigns[source], housing: housing, style: settings.hudStyle,
                glass: settings.glassEnabled, layout: settings.notchLayout
            )
            ZStack(alignment: settings.hudStyle == .notch ? .top : settings.hudPosition.alignment) {
                PreviewBackdrop()
                ViewThatFits(in: .horizontal) {
                    alert
                    alert.scaleEffect(0.8, anchor: .top).frame(width: 412)
                }
                .padding(housing == nil ? 12 : 0)
                .shadow(color: .black.opacity(housing == nil ? 0.22 : 0), radius: 10, y: 4)
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(height: 148)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            HStack {
                Picker("Preview", selection: $sampleIndex) {
                    ForEach(options.indices, id: \.self) { index in Text(options[index].rawValue).tag(index) }
                }
                Spacer()
                Button("Show on screen") { show(sample) }
                    .accessibilityLabel("Show on screen: \(example.rawValue)")
            }
            // Every reading in the sample is adjustable. A low sample stops at its threshold.
            ForEach(sample.levels) { reading in
                let key = example == .low ? "Low" : reading.id
                HStack {
                    Slider(value: Binding(get: { min(levels[key] ?? 0, limit) }, set: { levels[key] = $0 }), in: 0 ... limit) {
                        Text(AlertExample.labels[reading.id] ?? reading.id)
                    }
                    .accessibilityValue("\(reading.percent) percent")
                    Text("\(reading.percent)%").monospacedDigit().frame(width: 40, alignment: .trailing).accessibilityHidden(true)
                }
            }
        }
    }
}
