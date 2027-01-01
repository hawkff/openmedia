import OpenMediaCore
import SwiftUI

enum LevelIcon: Equatable {
    case system(String)
    case beats
    case bluetooth

    static func volume(_ snapshot: AudioSnapshot) -> Self {
        guard case let .bluetooth(modelUID) = snapshot.transport,
              snapshot.isMuted != true, let volume = snapshot.volume, volume > 0
        else { return .system(snapshot.symbol) }

        switch appleProduct(modelUID) {
        case 0x2002, 0x200F, 0x2030, 0x2036: return .system("airpods")
        case 0x2013: return .system("airpods.gen3")
        case 0x2019, 0x201B, 0x201C, 0x201E, 0x2020: return .airPods4
        case 0x200A, 0x201F, 0x202D: return .system("airpodsmax")
        case 0x200E: return .airPodsPro1
        case 0x2014, 0x2024: return .system("airpodspro")
        case 0x2027: return .airPodsPro3
        case 0x2003, 0x2005, 0x2006, 0x2009, 0x200B, 0x200C, 0x200D, 0x2010, 0x2011, 0x2012,
             0x2016, 0x2017, 0x201A, 0x201D, 0x2025, 0x2026, 0x202F, 0x2038, 0x2600: return .beats
        default: return namedOutput(snapshot.deviceName)
        }
    }

    /// Core Audio reports hex vendor and product IDs in either order. Apple uses vendor 004C.
    private static func appleProduct(_ modelUID: String?) -> UInt16? {
        guard let ids = modelUID?.split(whereSeparator: \.isWhitespace), ids.count == 2,
              let first = UInt16(ids[0], radix: 16), let second = UInt16(ids[1], radix: 16) else { return nil }
        if first == 0x004C { return second }
        return second == 0x004C ? first : nil
    }

    private static func namedOutput(_ name: String) -> Self {
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }
        let model = words.joined()
        if model.contains("airpodsmax") { return .system("airpodsmax") }
        if model.contains("airpodspro3") { return .airPodsPro3 }
        if model.contains("airpodspro") { return .system("airpodspro") }
        if model.contains("airpods4") { return .airPods4 }
        if model.contains("airpods3") { return .system("airpods.gen3") }
        if model.contains("airpods") { return .system("airpods") }
        if words.contains(where: { $0.hasPrefix("beats") || $0.hasPrefix("powerbeats") }) { return .beats }
        return .bluetooth
    }

    private static var airPods4: Self {
        if #available(macOS 15.2, *) { return .system("airpods.gen4") }
        return .system("airpods.gen3")
    }

    private static var airPodsPro1: Self {
        if #available(macOS 27, *) { return .system("airpods.pro.gen1") }
        return .system("airpodspro")
    }

    private static var airPodsPro3: Self {
        if #available(macOS 27, *) { return .system("airpods.pro.gen3") }
        return .system("airpodspro")
    }

    @ViewBuilder func image(size: CGFloat) -> some View {
        switch self {
        case let .system(name):
            Image(systemName: name).font(.system(size: size, weight: .semibold))
        case .beats:
            Circle()
                .overlay {
                    Circle().strokeBorder(lineWidth: size / 8).frame(width: size / 2, height: size / 2)
                        .blendMode(.destinationOut)
                    Rectangle().frame(width: size / 8, height: size / 2)
                        .offset(x: -3 * size / 16, y: -size / 4)
                        .blendMode(.destinationOut)
                }
                .compositingGroup()
                .frame(width: size, height: size)
        case .bluetooth:
            let unit = size / 16
            Path { path in
                path.move(to: CGPoint(x: 4 * unit, y: 4 * unit))
                path.addLine(to: CGPoint(x: 12 * unit, y: 12 * unit))
                path.addLine(to: CGPoint(x: 8 * unit, y: 15 * unit))
                path.addLine(to: CGPoint(x: 8 * unit, y: unit))
                path.addLine(to: CGPoint(x: 12 * unit, y: 4 * unit))
                path.addLine(to: CGPoint(x: 4 * unit, y: 12 * unit))
            }
            .stroke(style: StrokeStyle(lineWidth: 1.8 * unit, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
        }
    }
}
