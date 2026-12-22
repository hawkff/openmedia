import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PlayerSettings: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var playback: PlaybackController
    let showMedia: (Bool) -> Void
    @State private var selectionError: String?

    var body: some View {
        Section {
            Toggle("Hide Now Playing in full screen", isOn: Binding(
                get: { settings.fullScreenPlayback.enabled },
                set: { settings.fullScreenPlayback.setEnabled($0) }
            ))
            if settings.fullScreenPlayback.enabled {
                HStack(spacing: 16) {
                    Text("Hide").foregroundStyle(.secondary)
                    Toggle("Widgets", isOn: hidden(\.widgets))
                    Toggle("Hover player", isOn: hidden(\.hover))
                    Toggle("Track banners", isOn: hidden(\.banners))
                }
                .toggleStyle(.checkbox)
            }
        }
        Section("Provider") {
            Picker("Music source", selection: $settings.playerSource) {
                ForEach(PlayerSource.allCases, id: \.self) { source in
                    Text(source.rawValue).tag(source)
                }
            }
            if settings.playerSource == .custom || settings.unavailablePlayerPreset {
                HStack {
                    if settings.unavailablePlayerPreset {
                        Text("Choose the app again to reconnect.").settingsNote()
                        Button("Keep off") { settings.playerSource = .off }
                    } else if let id = settings.customPlayerID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                            .resizable().frame(width: 20, height: 20).accessibilityHidden(true)
                        Text(url.deletingPathExtension().lastPathComponent).lineLimit(1)
                    } else {
                        Text(settings.customPlayerID == nil ? "No app selected" : "App not found")
                    }
                    Spacer()
                    Button("Choose app…", action: chooseApp)
                }
                if let selectionError { Text(selectionError).settingsNote() }
            }
            if settings.playerSource == .custom || settings.playerSource == .youtubeMusic {
                Toggle(isOn: $settings.followChosenApp) {
                    Text("Keep showing this app when another app is active")
                    Text("The controls work only while it is the active player.")
                }
            }
            if settings.playerSource.usesSystemPlayer {
                Text(systemNote).settingsNote()
            } else if settings.playerSource != .off {
                Text("Choose a running player. OpenMedia requests Automation access only when you connect.").settingsNote()
            }
            if settings.playerSource != .off {
                PlayerSection(player: playback, style: settings.playerStyle, motion: settings.hudMotion)
            }
            if settings.playerSource == .spotify {
                Toggle("Download Spotify cover art", isOn: $settings.spotifyArtwork)
                Text("Spotify receives your IP address and cover request. OpenMedia keeps the thumbnail in memory.").settingsNote()
            }
        }
        if settings.hudStyle == .notch {
            Section("Camera notch") {
                NotchPreview(player: playback, sample: playback.track == nil, style: settings.playerStyle, motion: settings.hudMotion)
                widget("Leading", $settings.playerStyle.leading)
                widget("Trailing", $settings.playerStyle.trailing)
                Toggle("Keep widgets beside the camera", isOn: $settings.dockAtNotch)
                Toggle("Hide widgets when paused", isOn: $settings.playerStyle.hidePaused)
                Toggle("Expand player on hover", isOn: $settings.revealAtNotch)
                Text("Click a cover to pause or resume. Click the bars to open the player. Hover briefly over the camera to expand.")
                    .settingsNote()
            }
        }
        Section("Player appearance") {
            Toggle("Simple titles", isOn: $settings.playerStyle.simpleTitles)
            Toggle("Artwork gradient", isOn: $settings.playerStyle.gradient)
            Toggle("Show playback controls", isOn: $settings.playerStyle.showControls)
            HStack {
                Button("Preview sample") { showMedia(true) }
                Button("Show current track") { showMedia(false) }.disabled(playback.track == nil)
            }
        }
        Section("Track pop-ups") {
            Toggle("Show banner on track changes", isOn: $settings.showTrackChanges)
            if settings.showTrackChanges {
                Toggle("Also show on play", isOn: $settings.showOnPlay)
                Toggle("Also show on pause", isOn: $settings.showOnPause)
                Toggle("Show when the player is in front", isOn: $settings.showInPlayer)
            }
            Toggle("Fit width to track details", isOn: $settings.fitMediaWidth)
            HideDelay(seconds: $settings.mediaDuration)
        }
        if #available(macOS 27.3, *), let url = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension") {
            Section("macOS menu bar") {
                Text("macOS also shows Now Playing in the menu bar. To see it only in OpenMedia, turn off the player under Live Activities.")
                    .settingsNote()
                Link("Open Menu Bar settings", destination: url)
            }
        }
    }

    private func hidden(_ key: WritableKeyPath<FullScreenPlayback, Bool>) -> Binding<Bool> {
        Binding(get: { settings.fullScreenPlayback[keyPath: key] }, set: { value in
            var rules = settings.fullScreenPlayback
            rules[keyPath: key] = value
            rules.enabled = rules.widgets || rules.hover || rules.banners
            settings.fullScreenPlayback = rules
        })
    }

    private func widget(_ label: String, _ selection: Binding<NotchWidget>) -> some View {
        Picker(label, selection: selection) {
            ForEach(NotchWidget.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    private var systemNote: String {
        switch settings.playerSource {
        case .automatic:
            "Uses the active macOS Now Playing session, including browser tabs. Controls follow the active session."
        case .youtubeMusic:
            "Follows the YouTube Music desktop app. For a different client, choose Other app. For browser tabs, choose Automatic."
        default:
            settings.followChosenApp
                ? "Shows this app whenever it publishes to Now Playing."
                : "Shows this app only while macOS selects it for Now Playing. Controls follow the active session."
        }
    }

    private func chooseApp() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.applicationBundle]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        guard picker.runModal() == .OK, let url = picker.url else { return }
        guard let id = Bundle(url: url)?.bundleIdentifier, !id.isEmpty, id.utf8.count <= 255 else {
            selectionError = "Choose a Mac app with a bundle identifier."
            return
        }
        selectionError = nil
        settings.customPlayerID = id
        if settings.playerSource != .custom { settings.playerSource = .custom }
    }
}

struct NotchPreview: View {
    let player: PlaybackController
    let sample: Bool
    let style: PlayerStyle
    let motion: HUDMotion

    var body: some View {
        let gap = CGSize(width: 179, height: 32)
        VStack(spacing: 12) {
            // The strip is empty between songs, and a frame around an empty view takes no space. Draw it over a fixed one,
            // or the form can size the row without it and cut it off.
            Color.clear.frame(height: gap.height).overlay {
                MediaNotchStrip(player: player, preview: sample, gap: gap, style: style, motion: motion).fixedSize()
            }
            Text("Notch preview").font(.caption).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.bottom, 6)
    }
}
