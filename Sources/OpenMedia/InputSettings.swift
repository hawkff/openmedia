import AppKit
import SwiftUI

struct InputSettings: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var keys: DirectKeys
    @ObservedObject var native: NativeHUDController
    @ObservedObject var external: ExternalFeedback
    let shortcuts: KeyboardShortcuts

    private var supported: Bool { NativeBrightnessBackend.supportsOSVersion(ProcessInfo.processInfo.operatingSystemVersion) }

    var body: some View {
        if native.restorationRequired {
            Section("Recovery") {
                Text(native.statusMessage).fixedSize(horizontal: false, vertical: true)
                Button("Restore native indicators") {
                    if native.restoreNativeIndicators() { settings.replaceSystemHUD = false }
                }
            }
        }
        if !native.restorationRequired, settings.volumeSource == .system, settings.brightnessSource == .system {
            Section("Show OpenMedia pop-ups for the keys") {
                Text("macOS handles the volume and brightness keys now. OpenMedia can handle them and show its pop-up instead.")
                    .settingsNote()
                Button(supported ? "Use OpenMedia for volume and brightness" : "Use OpenMedia for volume") {
                    settings.volumeSource = .direct
                    if supported { settings.brightnessSource = .direct }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        Section("Who handles the keys") {
            sourcePicker("Volume and mute keys", level: "volume", works: true, popup: settings.volumeHUDEnabled, $settings.volumeSource)
            sourcePicker(
                "Brightness keys", level: "brightness", works: supported, popup: settings.brightnessHUDEnabled,
                $settings.brightnessSource
            )
        }
        if supported { KeyboardKeysSection(settings: settings, shortcuts: shortcuts) }
        if settings.usesDirectKeys {
            Section("OpenMedia key handling") {
                switch keys.state {
                case .off: Text("OpenMedia is not handling any keys.")
                case .permission:
                    Text("OpenMedia needs Accessibility access to handle these keys. Until you allow it, macOS handles them.").settingsNote()
                    HStack {
                        Button("Request Accessibility access…") { keys.requestAccess() }
                            .buttonStyle(.borderedProminent)
                        accessibilityLink
                    }
                case .active:
                    Label("OpenMedia is handling the selected keys", systemImage: "checkmark.circle")
                    if directIndicatorDisabled {
                        Text("A level indicator is off. Turn it on in Pop-ups to see the meter.").settingsNote()
                    }
                case .unavailable:
                    Text("OpenMedia stopped handling the keys. Check Accessibility in System Settings, then retry.").settingsNote()
                    HStack {
                        Button("Retry key handling") { keys.retry() }
                        accessibilityLink
                    }
                }
                Text("Hold Option and Shift while pressing a key for smaller steps. Other keys and shortcuts still go to macOS.")
                    .settingsNote()
                if settings.brightnessSource == .direct, supported {
                    Text("Brightness keys change the display chosen in Display, if the screen supports it.").settingsNote()
                }
            }
        }
        if settings.volumeSource == .betterDisplay || settings.brightnessSource == .betterDisplay {
            Section("BetterDisplay") {
                Text("Enable Dispatch OSD notifications in BetterDisplay. Turn off its own indicators if you see duplicates.").settingsNote()
            }
        }
        if settings.volumeSource == .lunar || settings.brightnessSource == .lunar {
            Section("Lunar") {
                Text(external.status).settingsNote()
                Button("Reconnect Lunar") { external.connectLunar() }
            }
        }
        // OpenMedia key handling suspends the guard, and other macOS versions refuse it. A saved switch stays reachable.
        if !native.restorationRequired, !settings.usesDirectKeys, NativeHUDController.supportsCurrentOS || settings.replaceSystemHUD {
            Section("macOS indicators (experimental)") {
                Toggle("Try to hide the macOS indicators", isOn: $settings.replaceSystemHUD)
                Text(
                    "OpenMedia shows its pop-up while macOS still handles the keys. This hides the volume and brightness indicators"
                        + " together, needs macOS 27.2.x, and both can still appear. For a reliable result, choose OpenMedia above."
                )
                .settingsNote()
                if settings.replaceSystemHUD {
                    if settings.wantsGuard {
                        Text(native.statusMessage).settingsNote()
                        if !native.isActive { Button("Retry hiding the indicators") { native.retry() } }
                    } else {
                        Text("Turn on a level indicator in Pop-ups to use this.").settingsNote()
                    }
                }
            }
        }
    }

    @ViewBuilder private var accessibilityLink: some View {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            Link("Open Accessibility settings", destination: url)
        }
    }

    private var directIndicatorDisabled: Bool {
        (settings.volumeSource == .direct && !settings.volumeHUDEnabled) ||
            (settings.brightnessSource == .direct && !settings.brightnessHUDEnabled)
    }

    /// What the current choice does right now, so the page never claims more than the app can do.
    /// `popup` is the matching switch in Pop-ups.
    private func summary(_ source: InputSource, level: String, usable: Bool, popup: Bool) -> String {
        switch source {
        case .system where settings.wantsGuard:
            "macOS changes the \(level). OpenMedia tries to hide the macOS indicator" + (popup ? " and show its pop-up." : ".")
        case .system: "macOS changes the \(level) and shows its own indicator."
        case .direct where !usable: "OpenMedia can't change the \(level) on this macOS version. macOS handles these keys."
        case .direct where keys.state != .active: "macOS handles these keys until OpenMedia can. See the status below."
        case .direct where popup: "OpenMedia changes the \(level) and shows its pop-up instead of the macOS indicator."
        case .direct: "OpenMedia changes the \(level). Its pop-up is off in Pop-ups."
        case .betterDisplay where !usable, .lunar where !usable: "\(source.rawValue) isn't installed. macOS handles these keys."
        case .betterDisplay, .lunar:
            "\(source.rawValue) keeps handling these keys. "
                + (popup ? "OpenMedia shows a pop-up when it reports a change." : "The OpenMedia pop-up is off in Pop-ups.")
        }
    }

    private func sourcePicker(
        _ label: String, level: String, works: Bool, popup: Bool, _ selection: Binding<InputSource>
    ) -> some View {
        let current = selection.wrappedValue
        let isInstalled: (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
        // An option that can't work here is offered only while it is the saved choice.
        let choices = InputSource.choices(keeping: current, installed: isInstalled).filter { works || $0 != .direct || $0 == current }
        let usable = current.apps.isEmpty ? works || current != .direct : current.apps.contains(where: isInstalled)
        return Picker(selection: selection) {
            ForEach(choices, id: \.self) { Text($0.title).tag($0) }
        } label: {
            Text(label)
            Text(summary(current, level: level, usable: usable, popup: popup))
        }
    }
}
