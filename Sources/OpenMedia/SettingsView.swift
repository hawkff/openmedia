import AppKit
import OpenMediaCore
import SwiftUI

enum SettingsPage: String, CaseIterable {
    case appearance = "Pop-ups"
    case input = "Key handling"
    case audio = "Sound"
    case display = "Display"
    case keyboard = "Keyboard brightness"
    case player = "Now Playing"
    case alerts = "Alerts"
    case general = "General"

    var symbol: String {
        switch self {
        case .appearance: "rectangle.topthird.inset.filled"
        case .input: "command"
        case .audio: "speaker.wave.2"
        case .display: "display"
        case .keyboard: "keyboard"
        case .player: "music.note"
        case .alerts: "bell"
        case .general: "gearshape"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var nativeHUD: NativeHUDController
    @ObservedObject var sound: SystemSoundSettings
    let audio: AudioController
    let brightness: BrightnessController
    let playback: PlaybackController
    let keyboard: KeyboardController
    let external: ExternalFeedback
    @ObservedObject var keys: DirectKeys
    let showMedia: (Bool) -> Void
    @ObservedObject var navigation: SettingsNavigation
    var alerts = DeviceAlerts()
    var hotKeys = LevelHotKeys()
    @ObservedObject var updates = UpdateChecker.shared
    @State private var confirmReset = false
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(SettingsPage.allCases, id: \.self) { page in
                    let selected = page == navigation.page
                    Button { navigation.page = page } label: {
                        HStack(spacing: 8) {
                            Image(systemName: page.symbol).frame(width: 20).accessibilityHidden(true)
                            Text(page.rawValue).fontWeight(selected ? .semibold : .regular)
                        }
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                        .padding(.horizontal, 10)
                        .background(selected ? Color.accentColor.opacity(0.19) : .clear, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                .padding(.horizontal, 8)
                Spacer(minLength: 12)
                if nativeHUD.restorationRequired {
                    Button { navigation.page = .input } label: {
                        Label("Recovery required", systemImage: "exclamationmark.triangle.fill")
                    }
                    .padding(.horizontal, 12)
                }
                Button("Quit OpenMedia") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q", modifiers: .command).padding(16)
            }
            .padding(.top, 12)
            .frame(width: 200)
            .background(Color(nsColor: .controlBackgroundColor))
            Divider()
            let page = navigation.page
            VStack(alignment: .leading, spacing: 0) {
                Text(page.rawValue).font(.title2.bold()).padding(.horizontal, 20).padding(.top, 18)
                    .accessibilityAddTraits(.isHeader)
                Form {
                    switch page {
                    case .appearance: appearance
                    case .input:
                        InputSettings(settings: settings, keys: keys, native: nativeHUD, external: external)
                    case .audio: audioSettings
                    case .display: display
                    case .keyboard: keyboardBrightness
                    case .player: PlayerSettings(settings: settings, playback: playback, showMedia: showMedia)
                    case .alerts: AlertSettings(settings: settings, alerts: alerts)
                    case .general: general
                    }
                }
                .formStyle(.grouped)
                .id(page)
            }
        }
        .frame(minWidth: 680, idealWidth: 728, minHeight: 420, idealHeight: 580)
    }

    @ViewBuilder private var appearance: some View {
        Section {
            VStack(spacing: 12) {
                Picker("Style", selection: $settings.hudStyle) {
                    ForEach(HUDStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().accessibilityLabel("Style")
                MeterPreview(settings: settings)
            }
            if settings.hudStyle == .notch {
                Picker("Notch layout", selection: $settings.notchLayout) {
                    ForEach(NotchLayout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                HStack(spacing: 12) {
                    Slider(value: $settings.notchThickness, in: NotchLayout.thicknessRange, step: 1) {
                        Text("Line thickness")
                    }
                    .accessibilityValue("\(Int(settings.notchThickness)) points")
                    Text("\(Int(settings.notchThickness)) pt").monospacedDigit().frame(width: 40, alignment: .trailing)
                        .accessibilityHidden(true)
                }
                if settings.notchLayout == .below {
                    Toggle("Show percentage beside the meter", isOn: $settings.notchPercentage)
                }
            }
            HStack {
                Text("Preview on screen")
                Spacer()
                Button("Volume") { audio.preview() }
                Button("Brightness") { brightness.preview() }
                Button("Track") { showMedia(true) }
            }
        }
        Section("Placement and motion") {
            Picker(selection: $settings.hudMotion) {
                ForEach(HUDMotion.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            } label: {
                Text("Motion")
                if settings.hudMotion == .system {
                    Text(systemReduceMotion ? "Reduce Motion is on." : "Reduce Motion is off.")
                } else {
                    Text("Applies only to OpenMedia pop-ups.")
                }
            }
            Picker("Show on", selection: $settings.hudScreen) {
                ForEach(HUDScreen.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if settings.hudStyle == .notch {
                Text("On displays without a camera notch, pop-ups appear below the menu bar.").settingsNote()
            } else {
                Picker(selection: $settings.hudPosition) {
                    ForEach(HUDPosition.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    Text("Position")
                    if settings.hudStyle.verticalWidth != nil {
                        Text("Choose Left or Right for a vertical meter.")
                    }
                }
                #if compiler(>=6.2)
                    if #available(macOS 26, *) { Toggle("Liquid Glass", isOn: $settings.glassEnabled) }
                #endif
            }
            HideDelay(seconds: $settings.hudDuration)
        }
        Section("Level indicators") {
            Toggle("Show volume", isOn: $settings.volumeHUDEnabled)
            Toggle("Show brightness", isOn: $settings.brightnessHUDEnabled)
            Toggle("Show keyboard brightness", isOn: $settings.keyboardEnabled)
            if settings.volumeSource == .system || settings.brightnessSource == .system {
                Button("Choose how hardware keys work…") { navigation.page = .input }
                Text("By default, macOS shows its own indicator for hardware keys. The controls in OpenMedia use the style above.")
                    .settingsNote()
            }
        }
    }

    @ViewBuilder private var audioSettings: some View {
        Section("Output") { OutputControls(controller: audio) }
        LevelShortcutsSection(group: .sound, settings: settings, hotKeys: hotKeys)
        Section("Feedback") {
            Toggle("Play macOS volume feedback", isOn: Binding(get: { sound.feedbackEnabled }, set: { sound.setFeedback($0) }))
            Text("This changes the system-wide sound preference. It stays in effect after OpenMedia quits.").settingsNote()
            if let error = sound.errorMessage { Text(error).settingsNote() }
            Button("Refresh sound preference") { sound.refresh() }
        }
    }

    @ViewBuilder private var display: some View {
        Section {
            BrightnessSection(controller: brightness)
            Text("The brightness keys and the slider use this display. If you disconnect it, select a display before adjusting brightness again.")
                .settingsNote()
        }
        if NativeBrightnessBackend.supportsCurrentOS { LevelShortcutsSection(group: .display, settings: settings, hotKeys: hotKeys) }
    }

    @ViewBuilder private var keyboardBrightness: some View {
        Section { KeyboardSection(keyboard: keyboard) }
        if NativeBrightnessBackend.supportsCurrentOS {
            Section("Screen brightness keys") { ControlKeysToggle(settings: settings, keys: keys) }
            LevelShortcutsSection(group: .keyboard, settings: settings, hotKeys: hotKeys)
        }
    }

    @ViewBuilder private var general: some View {
        Section("Startup") { LoginItemToggle() }
        Section("Updates") {
            Button(updates.checking ? "Checking for Updates…" : "Check for Updates…") { updates.check() }
                .disabled(updates.checking)
            Text("Checks public GitHub Releases only when you click. Updates never install automatically.").settingsNote()
        }
        DiagnosticsSection(
            settings: settings, native: nativeHUD, keys: keys, audio: audio,
            brightness: brightness, keyboard: keyboard, playback: playback
        )
        Section("Reset") {
            Button("Reset appearance and Now Playing…") { confirmReset = true }
                .alert("Reset appearance and Now Playing?", isPresented: $confirmReset) {
                    Button("Cancel", role: .cancel) {}
                    Button("Reset", role: .destructive) { settings.resetAppearanceAndPlayer() }
                } message: {
                    Text("This resets styles and timing and disconnects the player. Key choices, hardware and login settings stay unchanged.")
                }
        }
    }
}

private struct MeterPreview: View {
    @ObservedObject var settings: AppSettings
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { settings.hudMotion.isReduced(system: systemReduceMotion) }
    @State private var level = 0.625

    var body: some View {
        let sample = meter
        let alignment = settings.hudStyle == .notch ? Alignment.top : settings.hudPosition.alignment
        ZStack(alignment: alignment) {
            PreviewBackdrop()
            Group {
                if sample.position.isSide, let width = sample.style.verticalWidth {
                    sample.scaleEffect(0.72).frame(width: width * 0.72, height: 144)
                } else {
                    sample
                }
            }
            .padding(sample.housing == nil ? 12 : 0)
            .id(settings.hudStyle)
            .id(settings.hudPosition)
            .transition(.scale(scale: 0.94).combined(with: .opacity))
            .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
        }
        .environment(\.layoutDirection, .leftToRight)
        .frame(height: 168)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: settings.hudStyle)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: settings.hudPosition)
        HStack(spacing: 12) {
            let value = "\(Int((level * 100).rounded()))%"
            Slider(value: $level, in: 0 ... 1) { Text("Sample level") }
                .accessibilityValue(value)
            Text(value)
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }

    private var meter: HUDView {
        let snapshot = AudioSnapshot(
            deviceID: 0, deviceName: "Sample output", channels: [.init(element: 0, value: level)],
            canSetVolume: false, isMuted: false, canSetMute: false
        )
        var meter = HUDView(snapshot: snapshot, isPreview: false)
        meter.style = settings.hudStyle
        meter.motion = settings.hudMotion
        meter.position = settings.hudPosition
        meter.glass = settings.glassEnabled
        meter.showMeterPercentage = settings.notchPercentage
        meter.notchLayout = settings.notchLayout
        meter.notchThickness = settings.notchThickness
        if meter.style == .notch { meter.housing = settings.hudScreen.screen?.cameraHousing }
        return meter
    }
}

/// The wallpaper stand-in behind pop-up samples.
struct PreviewBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dusk = Color(red: 0.16, green: 0.30, blue: 0.51)
        let sky = Color(red: 0.52, green: 0.59, blue: 0.77)
        let dawn = Color(red: 0.93, green: 0.71, blue: 0.63)
        LinearGradient(colors: [dusk, sky, dawn], startPoint: .bottomLeading, endPoint: .topTrailing)
            .overlay {
                RadialGradient(
                    colors: [.white.opacity(0.38), .clear], center: .init(x: 0.24, y: 0.08),
                    startRadius: 0, endRadius: 175
                )
            }
            .brightness(scheme == .dark ? -0.22 : 0)
    }
}

extension Text {
    func settingsNote() -> some View {
        font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

struct HideDelay: View {
    @Binding var seconds: Double

    var body: some View {
        HStack(spacing: 12) {
            Slider(value: $seconds, in: 0.5 ... 5, step: 0.1) { Text("Hide after") }
                .accessibilityValue("\(seconds, specifier: "%.1f") seconds")
            Text("\(seconds, specifier: "%.1f") s").monospacedDigit()
        }
    }
}
