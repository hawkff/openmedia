import OpenMediaCore
import SwiftUI

struct HUDView: View {
    private let preview: Bool
    private let title: String
    private let meterLabel: String
    private let symbol: String
    private let reading: Double?
    private var status: String?
    private var target: Double? { reading.map { min(1, max(0, $0)) } }
    @State private var fill: Double?
    private var progress: Double? { reduceMotion || target == nil ? target : fill ?? target }
    private var percentage: Int? { reading.map { Int(($0 * 100).rounded()) } }
    private var valueText: String { status ?? percentage.map { "\($0)%" } ?? "Unavailable" }
    private let detail: String
    var style = HUDStyle.classic
    var position = HUDPosition.bottom
    var glass = false
    var housing: CameraHousing?
    var notchLayout = NotchLayout.below
    var notchThickness = NotchLayout.defaultThickness
    var showMeterPercentage = false
    var motion = HUDMotion.system
    var notchPressed = false
    var notchRevealed = true
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { motion.isReduced(system: systemReduceMotion) }
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    private var ink: Color { scheme == .dark ? .white : .black }

    init(snapshot: AudioSnapshot, isPreview: Bool) {
        preview = isPreview
        meterLabel = "Volume"
        title = isPreview ? "Volume preview" : meterLabel
        symbol = snapshot.symbol
        status = snapshot.isMuted == true ? "Muted" : nil
        reading = snapshot.volume.map { snapshot.isMuted == true ? 0 : $0 }
        detail = isPreview && snapshot.deviceID == 0 ? "Sample output" : snapshot.deviceName
    }

    init(external: ExternalAdjustment, display: String) {
        preview = false
        detail = display
        title = external.isBrightness ? "Brightness" : "Volume"
        meterLabel = title
        switch external.level {
        case let .mute(muted):
            symbol = muted ? "speaker.slash.fill" : "speaker.wave.2.fill"
            status = muted ? "Muted" : "Unmuted"
            reading = nil
        case let .volume(value), let .brightness(value):
            symbol = external.isBrightness ? "sun.max.fill" : AudioSnapshot.volumeSymbol(value)
            reading = (-1 ... 2).contains(value) ? value : nil
        }
    }

    init(keyboard value: Double, isPreview: Bool) {
        preview = isPreview
        meterLabel = "Keyboard"
        title = isPreview ? "Preview keyboard brightness" : "Keyboard brightness"
        symbol = "light.max"
        reading = (0 ... 1).contains(value) ? value : nil
        detail = "Built-in keyboard"
    }

    init(brightness: BrightnessSnapshot, isPreview: Bool) {
        preview = isPreview
        meterLabel = "Brightness"
        title = isPreview ? "Preview brightness" : meterLabel
        symbol = "sun.max.fill"
        reading = brightness.percentage == nil ? nil : brightness.value
        detail = brightness.target.name
    }

    var body: some View {
        Group {
            if position.isSide, style != .notch {
                HStack(spacing: 6) {
                    if position == .right { sideCaption }
                    meter
                    if position == .left { sideCaption }
                }
                .environment(\.layoutDirection, .leftToRight)
            } else {
                VStack(spacing: 5) {
                    meter
                    if preview, style != .notch { caption(title) }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(detail)")
        .accessibilityValue(valueText)
    }

    private var meter: some View {
        Group {
            switch style {
            case .classic: classic
            case .compact: compact
            case .circular: circular
            case .notch:
                notchMeter
                    .opacity(notchRevealed ? 1 : 0)
                    .animation(
                        reduceMotion ? nil : .easeOut(duration: notchRevealed ? 0.12 : 0.08)
                            .delay(notchRevealed ? 0.04 : 0),
                        value: notchRevealed
                    )
            }
        }
        // Changing the speaker symbol can force layout before SwiftUI animates the fill.
        .onAppear { fill = target }
        .onChange(of: target) { value in
            withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 1)) { fill = value }
        }
        .modifier(HUDBackground(style: style, glass: glass, attached: housing != nil, isMeter: true))
    }

    @ViewBuilder private var sideCaption: some View {
        if progress == nil, style.verticalWidth != nil {
            caption(preview ? "\(title): \(valueText)" : valueText)
        } else if preview {
            caption(title)
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.caption.weight(.medium)).lineLimit(1).fixedSize()
            .padding(.horizontal, 10).padding(.vertical, 3)
            .modifier(HUDBackground(style: .compact, glass: false, isMeter: true))
    }

    private var glyph: some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold))
            .frame(width: 24, height: 24)
            .contentTransition(.opacity)
    }

    @ViewBuilder private var classic: some View {
        if position.isSide, let width = style.verticalWidth {
            HStack(spacing: 10) {
                glyph
                if let progress { track(progress).frame(width: 10, height: 140) }
            }
            .frame(width: width, height: 200)
        } else {
            HStack(spacing: 12) {
                glyph
                if let progress {
                    track(progress).frame(height: 10)
                } else {
                    Text(valueText).font(.callout.weight(.medium)).frame(maxWidth: .infinity)
                }
            }
            .padding(.leading, 15).padding(.trailing, 20)
            .frame(width: 200, height: 50)
        }
    }

    private func track(_ value: Double) -> some View {
        GeometryReader { geometry in
            Capsule().fill(ink.opacity(contrast == .increased ? 0.26 : 0.18))
                .overlay(alignment: position.isSide ? .bottom : .leading) {
                    Capsule().fill(ink.opacity(0.88))
                        .frame(
                            width: position.isSide ? nil : geometry.size.width * value,
                            height: position.isSide ? geometry.size.height * value : nil
                        )
                }
        }
    }

    private var compact: some View {
        ZStack(alignment: .leading) {
            compactContent.foregroundStyle(.white)
                .background(.black.opacity(contrast == .increased ? 0.88 : 0.68))
            if let progress {
                // Both copies of the symbol meet at the moving fill edge, even below one key step.
                compactContent.foregroundStyle(.black).background(.white.opacity(0.94))
                    .mask {
                        Rectangle().scaleEffect(
                            x: position.isSide ? 1 : progress,
                            y: position.isSide ? progress : 1,
                            anchor: position.isSide ? .bottom : .leading
                        )
                    }
            }
        }
        .clipShape(Capsule())
    }

    @ViewBuilder private var compactContent: some View {
        if position.isSide, let width = style.verticalWidth {
            glyph.padding(.bottom, 10).frame(width: width, height: 200, alignment: .bottom)
        } else {
            HStack(spacing: 12) {
                glyph
                if progress == nil { Text(valueText).font(.callout.weight(.medium)) }
            }
            .padding(.horizontal, 12)
            .frame(width: 200, height: 40, alignment: .leading)
        }
    }

    private var circular: some View {
        ZStack {
            if let progress, let percentage {
                let sweep = 0.70
                let start = 270 - 180 * sweep
                let stroke = StrokeStyle(lineWidth: contrast == .increased ? 6 : 5, lineCap: .round)
                ZStack {
                    Circle().trim(from: 0, to: sweep)
                        .stroke(ink.opacity(0.20), style: stroke)
                    Circle().trim(from: 0, to: sweep * progress)
                        .stroke(ink.opacity(contrast == .increased ? 0.92 : 0.72), style: stroke)
                    Circle().fill(ink).frame(width: 5, height: 5)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(-1.5))
                        .offset(x: 23)
                        .rotationEffect(.degrees(360 * sweep * progress))
                }
                .frame(width: 46, height: 46)
                .rotationEffect(.degrees(start))
                .offset(y: -1)
                glyph.offset(y: -2)
                Text("\(percentage)")
                    .font(.system(size: 12, weight: .medium, design: .rounded).monospacedDigit())
                    .offset(y: 18)
            } else {
                VStack(spacing: 1) {
                    glyph
                    Text(valueText).font(.caption2).lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(width: 54)
            }
        }
        .frame(width: 64, height: 64)
    }
}

extension HUDView {
    private var sideWidth: CGFloat {
        meterLabel == "Volume" ? CameraHousing.sideWidth : CameraHousing.longSideWidth
    }

    var sideHousing: CameraHousing? {
        guard style == .notch, notchLayout == .sides, let housing, housing.availableSideWidth >= sideWidth else { return nil }
        return housing
    }

    private var notchIcon: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold)).frame(width: 20, alignment: .leading)
    }

    @ViewBuilder private var notchValue: some View {
        if let percentage {
            Text("\(percentage)%").font(.system(size: 12, weight: .medium).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.85)
                .frame(width: 40, alignment: .trailing)
        }
    }

    private func notchBar(_ level: Double) -> some View {
        let thickness = notchThickness + (notchPressed ? 2.5 : 0)
        let dim = notchThickness <= 3 ? 0.32 : 0.23
        return GeometryReader { geometry in
            let width = geometry.size.width + (notchPressed ? 3 : 0)
            let filled = level > 0 ? max(2, width * level) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(contrast == .increased ? 0.42 : dim)).frame(width: width)
                Capsule().fill(.white).frame(width: filled, height: min(thickness, filled))
            }
        }
        .frame(height: thickness)
    }

    @ViewBuilder private var notchMeter: some View {
        if let sideHousing {
            HStack(spacing: 0) {
                HStack(spacing: 5) {
                    notchIcon
                    Text(meterLabel).font(.system(size: 11, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.9)
                }
                .padding(.leading, 8)
                .frame(width: sideWidth, alignment: .leading)
                Color.clear.frame(width: sideHousing.rect.width)
                Group {
                    if let progress, let percentage {
                        HStack(spacing: 5) {
                            notchBar(progress)
                            Text("\(percentage)").font(.system(size: 10, weight: .bold).monospacedDigit())
                                .frame(width: 21, alignment: .trailing)
                        }
                        .padding(.horizontal, 7)
                    } else {
                        Text(valueText).font(.caption)
                    }
                }
                .frame(width: sideWidth)
            }
            .frame(height: sideHousing.rect.height)
            .padding(.horizontal, HousingBackground.lip)
            .environment(\.layoutDirection, .leftToRight)
        } else {
            VStack(spacing: 0) {
                if let housing {
                    Color.clear.frame(height: housing.rect.height)
                }
                HStack(spacing: 7) {
                    notchIcon
                    if let progress {
                        notchBar(progress)
                        if showMeterPercentage || notchLayout == .sides { notchValue }
                    } else {
                        Text(valueText).font(.caption).lineLimit(1)
                    }
                }
                .frame(height: 20)
                .padding(.horizontal, 10)
                .padding(.vertical, housing == nil ? 5 : 2.5)
                if preview {
                    Text(title).font(.caption2).padding(.bottom, 4)
                }
            }
            .frame(width: housing?.rect.width ?? 200)
            .padding(.horizontal, housing == nil ? 0 : HousingBackground.lip)
        }
    }
}
