import SwiftUI

enum NotchWidget: String, CaseIterable, Codable {
    case artwork = "Artwork"
    case vinyl = "Vinyl"
    case bars = "Bars"
    case off = "Off"

    var isCover: Bool { self == .artwork || self == .vinyl }
    var width: CGFloat { self == .off ? 0 : 38 }
}

struct PlayerStyle: Codable, Equatable {
    var leading = NotchWidget.artwork
    var trailing = NotchWidget.bars
    var hidePaused = false
    var simpleTitles = false
    var gradient = false
    var showControls = true

    func frame(around housing: CameraHousing) -> CGRect {
        let lip = HousingBackground.lip
        return CGRect(
            x: housing.rect.minX - leading.width - lip, y: housing.rect.minY,
            width: housing.rect.width + leading.width + trailing.width + 2 * lip, height: housing.rect.height
        )
    }

    func slots(around housing: CameraHousing) -> [(widget: NotchWidget, frame: CGRect)] {
        let rect = housing.rect
        var slots = [(NotchWidget, CGRect)]()
        if leading != .off {
            slots.append((leading, CGRect(x: rect.minX - leading.width, y: rect.minY, width: leading.width, height: rect.height)))
        }
        if trailing != .off {
            slots.append((trailing, CGRect(x: rect.maxX, y: rect.minY, width: trailing.width, height: rect.height)))
        }
        return slots
    }
}

@MainActor
extension PlayingTrack {
    var accent: Color {
        guard let artwork, let image = NSImage(data: artwork)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(
                  data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return .pink }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let pixel = context.data?.assumingMemoryBound(to: UInt8.self) else { return .pink }
        let color = NSColor(srgbRed: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
        return Color(hue: color.hueComponent, saturation: min(0.7, color.saturationComponent), brightness: 1)
    }
}

struct TrackArtwork: View {
    let data: Data?
    let size: CGFloat

    var body: some View {
        Group {
            if let data, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.48, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(LinearGradient(colors: [.pink, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.18))
        .accessibilityHidden(true)
    }
}

struct PlayerWidget: View {
    let kind: NotchWidget
    let track: PlayingTrack
    let size: CGFloat
    let motion: HUDMotion
    /// The player has gone quiet, so look paused before the track itself changes.
    var stopped = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let playing = track.playing && !stopped
        let moving = playing && !motion.isReduced(system: reduced)
        switch kind {
        case .artwork:
            TrackArtwork(data: track.artwork, size: size)
        case .vinyl:
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !moving)) { context in
                ZStack {
                    Circle().fill(.gray.gradient)
                    Circle().fill(.black.opacity(0.7)).padding(1)
                    ForEach(1 ... 3, id: \.self) { ring in
                        Circle().stroke(.white.opacity(0.16), lineWidth: 0.5).padding(size * CGFloat(ring) * 0.055)
                    }
                    TrackArtwork(data: track.artwork, size: size * 0.54).clipShape(Circle())
                        .rotationEffect(.degrees(moving ? context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 6) * 60 : 0))
                }
            }
            .frame(width: size, height: size)
        case .bars:
            let tint = track.accent
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !moving)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                HStack(spacing: 1.6) {
                    ForEach(0 ..< 5, id: \.self) { bar in
                        let wave = sin(t * (6 + Double(bar) * 0.79) + Double(bar) * 2.4)
                        let height = moving ? 10 + 5.5 * wave : playing ? [6, 11, 16, 9, 6][bar] : 4
                        Capsule().fill(tint).frame(width: 2.4, height: height)
                            .animation(.easeOut(duration: 0.2), value: moving)
                    }
                }
            }
            .frame(width: 20, height: 20)
        case .off:
            EmptyView()
        }
    }
}

struct MediaNotchStrip: View {
    @ObservedObject var player: PlaybackController
    let preview: Bool
    let gap: CGSize
    let style: PlayerStyle
    let motion: HUDMotion

    nonisolated static func diameter(_ height: CGFloat) -> CGFloat { min(22, max(1, height - 8)) }

    var body: some View {
        if let track = preview ? PlayingTrack.preview : player.track {
            let size = Self.diameter(gap.height)
            let stopped = !preview && player.waiting
            HStack(spacing: 0) {
                PlayerWidget(kind: style.leading, track: track, size: size, motion: motion, stopped: stopped)
                    .frame(width: style.leading.width)
                Color.clear.frame(width: gap.width)
                PlayerWidget(kind: style.trailing, track: track, size: size, motion: motion, stopped: stopped)
                    .frame(width: style.trailing.width)
            }
            .frame(height: gap.height)
            .padding(.horizontal, HousingBackground.lip)
            .environment(\.layoutDirection, .leftToRight)
            .modifier(HUDBackground(style: .notch, glass: false, attached: true, isMeter: true))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(track.title)
        }
    }
}
