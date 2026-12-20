import AppKit
import SwiftUI

struct CameraHousing: Equatable {
    static let sideWidth: CGFloat = 92
    static let longSideWidth: CGFloat = 116
    let rect: CGRect
    let availableSideWidth: CGFloat

    init?(left: CGRect?, right: CGRect?) {
        guard let left, let right, !left.isEmpty, !right.isEmpty, right.minX > left.maxX else { return nil }
        let bottom = max(left.minY, right.minY)
        let top = min(left.maxY, right.maxY)
        guard top > bottom else { return nil }
        rect = CGRect(x: left.maxX, y: bottom, width: right.minX - left.maxX, height: top - bottom)
        availableSideWidth = rect.height >= 24 ? max(0, min(left.width, right.width) - HousingBackground.lip) : 0
    }

    func origin(for size: CGSize) -> CGPoint {
        CGPoint(x: rect.midX - size.width / 2, y: rect.maxY - size.height)
    }
}

extension NSScreen {
    var cameraHousing: CameraHousing? {
        CameraHousing(left: auxiliaryTopLeftArea, right: auxiliaryTopRightArea)
    }
}

/// AppKit normally constrains windows below the menu bar, including nonactivating panels.
final class HUDPanel: NSPanel {
    var attachesToHousing = false {
        didSet {
            level = attachesToHousing ? .init(rawValue: NSWindow.Level.statusBar.rawValue + 1) : .floating
            hasShadow = !attachesToHousing
        }
    }

    static func cameraPanel() -> HUDPanel {
        let panel = HUDPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.attachesToHousing = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        attachesToHousing ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }
}

struct HousingBackground: Shape {
    static let lip: CGFloat = 5
    var flatBottom = false

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let lip = Self.lip
        let radius = flatBottom ? 0 : min(rect.height / 2, 14)
        path.move(to: .zero)
        path.addQuadCurve(to: CGPoint(x: lip, y: lip), control: CGPoint(x: lip, y: 0))
        path.addLine(to: CGPoint(x: lip, y: rect.height - radius))
        path.addQuadCurve(to: CGPoint(x: lip + radius, y: rect.height), control: CGPoint(x: lip, y: rect.height))
        path.addLine(to: CGPoint(x: rect.width - lip - radius, y: rect.height))
        path.addQuadCurve(to: CGPoint(x: rect.width - lip, y: rect.height - radius), control: CGPoint(x: rect.width - lip, y: rect.height))
        path.addLine(to: CGPoint(x: rect.width - lip, y: lip))
        path.addQuadCurve(to: CGPoint(x: rect.width, y: 0), control: CGPoint(x: rect.width - lip, y: 0))
        path.closeSubpath()
        return path
    }
}
