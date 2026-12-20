import AppKit
import OpenMediaCore
import SwiftUI

extension HUDPosition {
    var alignment: Alignment {
        switch self {
        case .left: .leading
        case .center: .center
        case .right: .trailing
        case .topLeft: .topLeading
        case .top: .top
        case .topRight: .topTrailing
        case .bottomLeft: .bottomLeading
        case .bottom: .bottom
        case .bottomRight: .bottomTrailing
        }
    }

    func levelFrame(size: CGSize, screen: CGRect, visible: CGRect, style: HUDStyle) -> CGRect {
        let inset: CGFloat = 10
        let horizontalInset = inset + (isSide ? (style.verticalWidth ?? 0) / 2 : 0)
        let x: CGFloat = switch alignment.horizontal {
        case .leading: visible.minX + horizontalInset
        case .trailing: visible.maxX - size.width - horizontalInset
        default: visible.midX - size.width / 2
        }
        let y: CGFloat = switch alignment.vertical {
        case .top: visible.maxY - size.height - inset
        case .bottom: visible.minY + inset
        default: (isSide ? screen.midY : visible.midY) - size.height / 2
        }
        return CGRect(
            x: max(visible.minX, min(x, visible.maxX - size.width)),
            y: max(visible.minY, min(y, visible.maxY - size.height)),
            width: size.width, height: size.height
        )
    }
}

enum HUDScreen: String, CaseIterable {
    case active = "Active display"
    case pointer = "Display with pointer"
    case internalDisplay = "Built-in display"

    var screen: NSScreen? {
        let screens = NSScreen.screens
        let fallback = NSScreen.main ?? screens.first
        switch self {
        case .active: return fallback
        case .pointer: return screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? fallback
        case .internalDisplay:
            return screens.first {
                guard let id = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
                return CGDisplayIsBuiltin(id.uint32Value) != 0
            } ?? fallback
        }
    }
}

enum NotchLayout: String, CaseIterable {
    case below = "Below"
    case sides = "Sides"

    static let thicknessRange = 2.0 ... 10.0
    static let defaultThickness = 5.0

    static func thickness(_ value: Double) -> Double {
        guard value.isFinite else { return defaultThickness }
        return min(thicknessRange.upperBound, max(thicknessRange.lowerBound, value.rounded()))
    }
}

enum HUDMotion: String, CaseIterable {
    case system = "Follow macOS"
    case animate = "Animate"
    case reduced = "Reduced"

    func isReduced(system: Bool) -> Bool {
        switch self {
        case .system: system
        case .animate: false
        case .reduced: true
        }
    }
}

enum HUDStyle: String, CaseIterable {
    case classic = "Classic"
    case compact = "Compact"
    case circular = "Circular"
    case notch = "Notch"

    var verticalWidth: CGFloat? {
        switch self {
        case .compact: 46
        case .classic: 66
        case .circular, .notch: nil
        }
    }

    @MainActor static var displayDefault: Self {
        NSScreen.screens.contains { $0.cameraHousing != nil } ? .notch : .classic
    }
}

struct HUDBackground: ViewModifier {
    let style: HUDStyle
    let glass: Bool
    var attached = false
    var isMeter = false
    var playerBody = false
    @Environment(\.accessibilityReduceTransparency) private var opaque

    func body(content: Content) -> some View {
        if attached {
            let dark = content.environment(\.colorScheme, .dark).foregroundStyle(.white)
            if !playerBody {
                dark.background(.black, in: HousingBackground())
            } else {
                dark.background(.black).clipShape(PlayerBase())
            }
        } else if style == .notch {
            content.environment(\.colorScheme, .dark).foregroundStyle(.white).background(.black, in: RoundedRectangle(cornerRadius: 18))
        } else if isMeter {
            surface(content, in: Capsule())
                .overlay(Capsule().strokeBorder(.primary.opacity(0.16), lineWidth: 0.5))
        } else {
            surface(content, in: RoundedRectangle(cornerRadius: style == .compact ? 30 : 18))
        }
    }

    @ViewBuilder private func surface(_ content: Content, in shape: some Shape) -> some View {
        if opaque {
            content.background(Color(nsColor: .windowBackgroundColor), in: shape)
        } else {
            #if compiler(>=6.2)
                if #available(macOS 26, *), glass {
                    if isMeter {
                        // Glass can dim foreground shapes. Keep the track above the material.
                        content.background { Color.clear.glassEffect(.regular, in: shape) }
                    } else {
                        content.glassEffect(.regular, in: shape)
                    }
                } else {
                    content.background(.regularMaterial, in: shape)
                }
            #else
                content.background(.regularMaterial, in: shape)
            #endif
        }
    }
}
