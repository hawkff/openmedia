import SwiftUI

enum AlertSource: String, CaseIterable {
    case headphones = "Headphones"
    case battery = "Mac battery"
}

enum BatteryGauge: String, CaseIterable, Codable {
    case ring = "Ring"
    case fill = "Fill"
    case text = "Text"
}

struct AlertDesign: Codable, Equatable {
    var gauge = BatteryGauge.ring
    var compact = true
}

struct AlertDesigns: Codable, Equatable {
    var headphones = AlertDesign()
    var battery = AlertDesign()

    subscript(source: AlertSource) -> AlertDesign {
        get { source == .headphones ? headphones : battery }
        set {
            if source == .headphones { headphones = newValue } else { battery = newValue }
        }
    }
}

struct BatteryIndicator: View {
    let reading: BatteryReading
    let gauge: BatteryGauge
    let size: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    private var color: Color { Color(nsColor: reading.low ? .systemRed : .systemGreen) }
    private var fraction: CGFloat { CGFloat(reading.percent) / 100 }

    private var number: some View {
        Text(gauge == .text || size > 34 ? "\(reading.percent)%" : "\(reading.percent)")
            .font(.system(size: min(13, size * 0.37), weight: .semibold, design: .rounded))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
    }

    var body: some View {
        Group {
            switch gauge {
            case .ring:
                let stroke = size * (contrast == .increased ? 0.11 : 0.09)
                ZStack {
                    let track = reading.low ? 0.55 : contrast == .increased ? 0.42 : 0.24
                    Circle().strokeBorder(color.opacity(track), lineWidth: stroke)
                    Circle().inset(by: stroke / 2).trim(from: 0, to: fraction)
                        .stroke(color, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    number.frame(width: size - stroke * 2 - 2)
                }
                .frame(width: size, height: size)
            case .fill:
                ZStack {
                    color.opacity(0.18)
                    number
                    ZStack {
                        color
                        number.foregroundStyle(.black)
                    }
                    .mask(alignment: .bottom) { Rectangle().frame(height: size * fraction) }
                }
                .frame(width: size, height: size)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(color, lineWidth: 1))
            case .text:
                number.foregroundStyle(color).frame(width: size + 2)
                    .padding(.vertical, 3).background(.black, in: RoundedRectangle(cornerRadius: 5))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reading.id)
        .accessibilityValue("\(reading.percent) percent")
    }
}

struct DeviceAlertView: View {
    let alert: DeviceAlert
    let design: AlertDesign
    let housing: CameraHousing?
    let style: HUDStyle
    let glass: Bool
    let layout: NotchLayout

    private var sideWidth: CGFloat { alert.levels.count >= 3 ? 162 : 108 }

    var usesSides: Bool {
        guard style == .notch, layout == .sides, design.compact, let housing else { return false }
        return housing.rect.height >= 28 && housing.availableSideWidth >= sideWidth
    }

    var body: some View {
        Group {
            if usesSides, let housing {
                sides(housing)
            } else {
                VStack(spacing: 0) {
                    if let housing { Color.clear.frame(height: housing.rect.height) }
                    row
                }
                .frame(minWidth: housing?.rect.width)
            }
        }
        .modifier(HUDBackground(style: style, glass: glass, attached: housing != nil))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(alert.announcement)
    }

    private var icon: some View {
        Image(systemName: alert.symbol).symbolRenderingMode(.monochrome).accessibilityHidden(true)
    }

    private func sides(_ housing: CameraHousing) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                icon.font(.system(size: 16, weight: .medium))
                VStack(alignment: .leading, spacing: 0) {
                    Text(alert.title).font(.system(size: 11, weight: .semibold))
                    if alert.source == .headphones, !alert.levels.isEmpty {
                        Text(alert.detail).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 7).frame(width: sideWidth)
            Color.clear.frame(width: housing.rect.width)
            HStack(spacing: 6) {
                if alert.levels.isEmpty {
                    Text(alert.detail).font(.callout.weight(.medium))
                }
                ForEach(alert.levels) { reading in
                    HStack(spacing: 2) {
                        if alert.showsComponents, reading.id != "Battery" {
                            Text(reading.id == "Case" || alert.levels.count == 1 ? reading.id : String(reading.id.prefix(1)))
                                .font(.caption2.weight(.medium)).fixedSize()
                        }
                        BatteryIndicator(reading: reading, gauge: design.gauge, size: min(28, housing.rect.height - 2))
                    }
                }
            }
            .padding(.horizontal, 5).frame(width: sideWidth)
        }
        .frame(height: housing.rect.height)
        .padding(.horizontal, HousingBackground.lip)
        .environment(\.layoutDirection, .leftToRight)
    }

    private var row: some View {
        HStack(spacing: 12) {
            icon.font(.system(size: 23, weight: .medium)).frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                if design.compact, alert.source == .battery {
                    Text(alert.title).font(.headline)
                } else {
                    Text(alert.title).font(.headline).frame(maxWidth: design.compact ? 126 : nil, alignment: .leading)
                    Text(alert.detail).font(.callout).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            if !design.compact { Spacer(minLength: 0) }
            ForEach(alert.levels) { reading in
                VStack(spacing: 3) {
                    BatteryIndicator(reading: reading, gauge: design.gauge, size: design.compact ? 34 : 42)
                    if alert.showsComponents, reading.id != "Battery" {
                        Text(reading.id).font(.caption2.weight(.medium))
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, design.compact ? 9 : 13)
        .frame(width: design.compact ? nil : 340)
        .fixedSize(horizontal: true, vertical: false)
    }
}
