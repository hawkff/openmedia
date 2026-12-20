import SwiftUI

struct LevelPopup: View {
    static let exitDuration = 0.16
    let meter: HUDView
    var limitPress: UUID?
    var dismissing = false
    @State private var pressed = false
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    private var reduceMotion: Bool { meter.motion.isReduced(system: systemReduceMotion) }
    private var stretching: Bool { pressed && limitPress != nil && !reduceMotion }

    private var vertical: Bool { meter.position.isSide && meter.style.verticalWidth != nil }

    var stretchMargin: CGSize {
        guard limitPress != nil else { return .zero }
        switch meter.style {
        case .classic, .compact:
            return vertical ? CGSize(width: 0, height: 10) : CGSize(width: 10, height: 0)
        case .circular:
            return CGSize(width: 4, height: 4)
        case .notch:
            return .zero
        }
    }

    private var scale: CGSize {
        guard stretching else { return CGSize(width: 1, height: 1) }
        switch meter.style {
        case .classic, .compact:
            return vertical ? CGSize(width: 0.89, height: 1.08) : CGSize(width: 1.08, height: 0.89)
        case .circular:
            return CGSize(width: 1.08, height: 1.08)
        case .notch:
            return CGSize(width: 1, height: 1)
        }
    }

    private var visible: Bool { reduceMotion || (appeared && !dismissing) }

    private var transition: Animation? {
        guard !reduceMotion else { return nil }
        if !visible { return .easeIn(duration: Self.exitDuration) }
        if meter.sideHousing != nil { return .timingCurve(0.16, 1, 0.3, 1, duration: 0.22) }
        if meter.housing != nil { return .spring(response: 0.26, dampingFraction: 0.9) }
        return .easeOut(duration: 0.17)
    }

    private var content: HUDView {
        var content = meter
        content.notchPressed = stretching
        content.notchRevealed = visible || meter.housing == nil
        return content
    }

    private var anchor: UnitPoint {
        if meter.style == .notch { return .top }
        switch meter.position {
        case .left: return .leading
        case .right: return .trailing
        default: return .center
        }
    }

    var body: some View {
        Group {
            if let housing = meter.housing {
                // Expand from the camera without scaling text or moving the window.
                content.mask {
                    GeometryReader { bounds in
                        HousingBackground()
                            .frame(
                                width: visible ? bounds.size.width : housing.rect.width,
                                height: visible ? bounds.size.height : housing.rect.height
                            )
                            .frame(maxWidth: .infinity, alignment: .top)
                    }
                }
            } else {
                content
                    .scaleEffect(scale)
                    .padding(.horizontal, stretchMargin.width)
                    .padding(.vertical, stretchMargin.height)
                    .scaleEffect(visible ? 1 : 0.94, anchor: anchor)
                    .blur(radius: visible || meter.style == .notch ? 0 : 3)
                    .opacity(visible ? 1 : 0)
            }
        }
        .animation(transition, value: visible)
        .onAppear { appeared = true }
        .task(id: limitPress) {
            guard limitPress != nil, !reduceMotion else {
                pressed = false
                return
            }
            withAnimation(.easeOut(duration: 0.09)) { pressed = true }
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.28, dampingFraction: 0.68)) { pressed = false }
        }
    }
}
