import AppKit
import ApplicationServices
import OSLog
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum AppDiagnostic {
    private static let log = Logger(subsystem: "io.github.hawkff.OpenMedia", category: "Status")
    private static var events: [(date: Date, message: String)] = []

    /// Keep a bounded copy of app status so opening the report never waits on the system log store.
    static func record(_ message: String) {
        log.notice("\(message, privacy: .public)")
        // Holding a key repeats the same message.
        if events.last?.message == message { events.removeLast() }
        events.append((.now, message))
        if events.count > 100 { events.removeFirst() }
    }

    static func recentEntries() -> String {
        let since = Date(timeIntervalSinceNow: -1800)
        let lines = events.filter { $0.date >= since }.map {
            "\($0.date.formatted(date: .omitted, time: .standard))  \($0.message)"
        }
        return lines.isEmpty ? "No recent status entries." : lines.joined(separator: "\n")
    }
}

private struct DiagnosticReport: Identifiable {
    let id = UUID()
    let text: String
}

struct DiagnosticsSection: View {
    let settings: AppSettings
    let native: NativeHUDController
    let keys: DirectKeys
    let audio: AudioController
    let brightness: BrightnessController
    let keyboard: KeyboardController
    let playback: PlaybackController
    @State private var report: DiagnosticReport?

    var body: some View {
        Section("Diagnostics") {
            Button("Preview diagnostic report") { report = DiagnosticReport(text: reportText) }
            Text("Review key access, pop-up settings and device support. The report stays local and omits track titles and device names.")
                .settingsNote()
        }
        .sheet(item: $report) { snapshot in
            DiagnosticSheet(report: snapshot.text)
        }
    }

    var reportText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
        let position = settings.hudStyle == .notch
            ? "\(settings.notchLayout.rawValue), \(Int(settings.notchThickness)) pt"
            : settings.hudPosition.title
        let reduced = settings.hudMotion.isReduced(system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let trust = AXIsProcessTrusted() ? "Granted" : "Not granted"
        return """
        OpenMedia \(version) • macOS \(ProcessInfo.processInfo.operatingSystemVersionString)

        Keys and permissions
        \(KeyAccess.current.page): \(trust)
        OpenMedia key handling: \(keys.state.rawValue)
        Volume keys: \(settings.volumeSource.title)
        Brightness keys: \(settings.brightnessSource.title)
        Control with brightness keys: \(settings.controlBrightnessKeys ? "On" : "Off")
        Own shortcuts: \(ownShortcuts)
        Hide macOS indicators: \(suppression)

        Pop-ups
        Style: \(settings.hudStyle.rawValue), \(position), \(settings.hudScreen.rawValue)
        Motion: \(settings.hudMotion.rawValue) (\(reduced ? "reduced" : "animated"))
        Volume: \(settings.volumeHUDEnabled ? "On" : "Off")
        Brightness: \(settings.brightnessHUDEnabled ? "On" : "Off")
        Track changes: \(settings.showTrackChanges ? "On" : "Off")

        Controls
        Audio: \(audioStatus)
        Display brightness: \(displayStatus)
        Keyboard brightness: \(keyboardStatus)
        Player: \(playerStatus)

        Recent status (last 30 minutes, up to 100 entries)
        \(AppDiagnostic.recentEntries())
        """
    }

    private var ownShortcuts: String {
        let on = LevelGroup.allCases.filter { settings.shortcuts[$0]?.enabled == true }.map(\.name)
        return on.isEmpty ? "Off" : on.joined(separator: ", ")
    }

    private var suppression: String {
        if native.restorationRequired { return "Recovery required in Key handling" }
        guard settings.replaceSystemHUD else { return "Off" }
        if settings.usesDirectKeys { return "Paused by OpenMedia key handling" }
        if !settings.wantsGuard { return "No level indicators enabled" }
        return native.statusMessage
    }

    private var audioStatus: String {
        if audio.requiresRefresh { return "Refresh required in Sound" }
        if audio.errorMessage != nil { return "Error. Refresh output in Sound." }
        guard let output = audio.snapshot else { return "No output reading" }
        let volume = output.canSetVolume ? "Volume writable" : "Volume unavailable"
        return volume + (output.canSetMute ? ", mute writable" : ", mute unavailable")
    }

    private var displayStatus: String {
        guard NativeBrightnessBackend.supportsCurrentOS else {
            return "Unsupported on this macOS version"
        }
        if brightness.errorMessage != nil { return "Unavailable. Check the target in Display." }
        return brightness.snapshot == nil ? "No reading. Open Display to check." : "Last reading available"
    }

    private var keyboardStatus: String {
        if keyboard.error != nil { return "Unavailable" }
        return keyboard.value == nil ? "No reading. Open Keyboard brightness to check." : "Last reading available"
    }

    private var playerStatus: String {
        guard settings.playerSource != .off else { return "Off" }
        let source = settings.playerSource.rawValue
        if playback.needsAccess { return "\(source) needs Automation access" }
        if playback.commandError != nil { return "\(source) command failed" }
        guard let track = playback.track else { return "\(source), no active track" }
        return "\(source), \(track.playing ? "playing" : "paused")"
    }
}

private struct DiagnosticSheet: View {
    let report: String
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Diagnostic report").font(.title2.bold())
            ScrollView {
                Text(report).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let error { Text(error).font(.callout) }
            Divider()
            HStack {
                Button {
                    let board = NSPasteboard.general
                    board.clearContents()
                    copied = board.setString(report, forType: .string)
                    error = copied ? nil : "Could not copy the report. Try Save instead."
                } label: {
                    Text(copied ? "Copied" : "Copy").frame(minWidth: 48)
                }
                Button("Save…") { save() }
                Button("Mail draft…") { compose() }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 500, height: 440)
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "OpenMedia diagnostics.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try report.write(to: url, atomically: true, encoding: .utf8)
            error = nil
        } catch {
            self.error = "Could not save the report: \(error.localizedDescription)"
        }
    }

    private func compose() {
        guard let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: [report]) else {
            error = "No mail composer is available. Save the report instead."
            return
        }
        error = nil
        service.subject = "OpenMedia feedback"
        service.perform(withItems: [report])
    }
}
