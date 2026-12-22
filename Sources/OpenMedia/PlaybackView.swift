import PlayerBridge
import SwiftUI

struct PlayerBase: Shape {
    func path(in rect: CGRect) -> Path {
        let radius = min(rect.height / 2, 22)
        var path = Path(roundedRect: rect, cornerRadius: radius)
        path.addRect(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: radius))
        return path
    }
}

struct PlayerSection: View {
    @ObservedObject var player: PlaybackController
    let style: PlayerStyle
    let motion: HUDMotion

    var body: some View {
        if player.track != nil {
            MediaPopup(player: player, preview: false, style: style, motion: motion)
            if let error = player.commandError {
                Text(error).font(.callout)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(player.message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(player.needsAccess ? "Request Automation access…" : "Reconnect") { player.connect() }
                    .disabled(player.sending)
            }
        }
    }
}

struct MediaPopup: View {
    @ObservedObject var player: PlaybackController
    let preview: Bool
    var close: (() -> Void)?
    var style = PlayerStyle()
    var motion = HUDMotion.system

    var body: some View {
        if let track = preview ? PlayingTrack.preview : player.track {
            let waiting = !preview && player.waiting
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    if preview {
                        TrackArtwork(data: track.artwork, size: 56)
                    } else {
                        Button { player.send(.playPause) } label: {
                            TrackArtwork(data: track.artwork, size: 56)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(track.playing ? "Pause" : "Play")
                        .disabled(player.sending || waiting || !track.allows(.playPause))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title).font(.system(size: 14, weight: .semibold))
                        if !track.artist.isEmpty { Text(track.artist).font(.callout).foregroundStyle(.secondary) }
                        if !style.simpleTitles, !track.album.isEmpty {
                            Text(track.album).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    PlayerWidget(kind: .bars, track: track, size: 20, motion: motion, stopped: waiting)
                        .accessibilityHidden(true)
                    if let close { DismissTrack(close: close) }
                }
                if let time = track.time {
                    TrackScrubber(
                        time: time, playing: !preview && track.playing, until: preview ? nil : player.silentSince,
                        tint: close == nil ? nil : track.accent
                    ) {
                        player.seek(to: $0, trackID: track.id)
                    }
                    .id(track.id)
                    .disabled(preview || player.sending || waiting || !track.allows(.seekTo))
                }
                if style.showControls {
                    transport(track).disabled(preview || player.sending || waiting)
                }
            }
            .background {
                if style.gradient {
                    LinearGradient(colors: [.clear, track.accent.opacity(0.20)], startPoint: .top, endPoint: .bottom)
                        .padding(-14)
                }
            }
        }
    }

    @ViewBuilder
    private func transport(_ track: PlayingTrack) -> some View {
        if close != nil {
            HStack(spacing: 36) {
                control("Previous track", "backward.fill", .previous)
                control(track.playing ? "Pause" : "Play", track.playing ? "pause.fill" : "play.fill", .playPause)
                    .font(.system(size: 28))
                control("Next track", "forward.fill", .next)
            }
            .font(.system(size: 19))
        } else {
            HStack(spacing: 10) {
                if !player.source.usesSystemPlayer { control("Back 15 seconds", "gobackward.15", .seekBack) }
                control("Previous track", "backward.end.fill", .previous)
                control(track.playing ? "Pause" : "Play", track.playing ? "pause.fill" : "play.fill", .playPause)
                    .font(.title2)
                control("Next track", "forward.end.fill", .next)
                if !player.source.usesSystemPlayer {
                    control("Forward 15 seconds", "goforward.15", .seekForward)
                    Menu {
                        Button("Shuffle on") { player.send(.shuffleOn) }
                        Button("Shuffle off") { player.send(.shuffleOff) }
                        Divider()
                        Button("Repeat off") { player.send(.repeatOff) }
                        Button("Repeat all") { player.send(.repeatAll) }
                        if player.source == .music { Button("Repeat one") { player.send(.repeatOne) } }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("More playback controls")
                }
            }
            .font(.title3)
        }
    }

    private func control(_ label: String, _ symbol: String, _ action: OMPlayerAction) -> some View {
        Button { player.send(action) } label: {
            Image(systemName: symbol).frame(width: 26, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.borderless).accessibilityLabel(label).help(label)
        .disabled(!preview && player.track?.allows(action) != true)
    }
}

private struct TrackScrubber: View {
    let time: TrackTime
    let playing: Bool
    /// The moment playback went quiet. The position stops there.
    let until: Date?
    let tint: Color?
    let seek: (Double) -> Void
    @FocusState private var focused: Bool
    @State private var draft: Double?
    @State private var dragging = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let position = draft ?? time.position(at: min(context.date, until ?? context.date), playing: playing)
            HStack(spacing: 8) {
                Text(clock(position))
                Slider(value: Binding(get: { position }, set: { value in
                    if dragging { draft = value } else { seek(value) }
                }), in: 0 ... time.duration, onEditingChanged: { editing in
                    dragging = editing
                    if !editing, let draft {
                        seek(draft)
                        self.draft = nil
                    }
                })
                .labelsHidden()
                .focused($focused)
                .opacity(tint == nil || focused ? 1 : 0.02)
                .overlay {
                    if let tint, !focused {
                        GeometryReader { proxy in
                            Capsule().fill(.primary.opacity(0.25))
                                .overlay(alignment: .leading) {
                                    Capsule().fill(tint).frame(width: proxy.size.width * min(1, position / time.duration))
                                }
                        }
                        .frame(height: dragging ? 10 : 8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
                .accessibilityLabel("Playback position")
                .accessibilityValue("\(clock(position)) of \(clock(time.duration))")
                Text(clock(time.duration))
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private func clock(_ seconds: Double) -> String {
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct DismissTrack: View {
    let close: () -> Void

    var body: some View {
        Button(action: close) {
            Image(systemName: "xmark.circle.fill").font(.title3).frame(width: 24, height: 24)
        }
        .buttonStyle(.borderless).accessibilityLabel("Dismiss").help("Dismiss")
    }
}

struct CompactMediaPopup: View {
    @ObservedObject var player: PlaybackController
    let preview: Bool
    let expand: () -> Void
    let close: () -> Void

    var body: some View {
        if let track = preview ? PlayingTrack.preview : player.track {
            HStack(spacing: 8) {
                Button(action: expand) {
                    HStack(spacing: 10) {
                        TrackArtwork(data: track.artwork, size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title).font(.headline)
                            Text(preview ? "Preview" : track.artist.isEmpty ? player.source.rawValue : track.artist)
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Expand Now Playing: \(track.title)")
                .help("Expand Now Playing")
                DismissTrack(close: close)
            }
            .padding(.horizontal, 16)
            .frame(height: 55)
            .accessibilityAction(.escape, close)
        }
    }
}

extension PlaybackController {
    var activeBundleID: String? { track?.client?.parent ?? track?.client?.bundle ?? source.bundleID }

    /// The last track stays on screen in case the next one follows. No command can reach the player until then.
    var waiting: Bool { silentSince != nil }
}
