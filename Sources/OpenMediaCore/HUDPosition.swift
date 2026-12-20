public enum HUDPosition: String, CaseIterable, Sendable {
    case left, center, right
    case topLeft, top, topRight
    case bottomLeft, bottom, bottomRight

    public var isSide: Bool {
        self == .left || self == .right
    }

    public var title: String {
        switch self {
        case .left: "Left"
        case .center: "Center"
        case .right: "Right"
        case .topLeft: "Top Left"
        case .top: "Top"
        case .topRight: "Top Right"
        case .bottomLeft: "Bottom Left"
        case .bottom: "Bottom"
        case .bottomRight: "Bottom Right"
        }
    }
}
