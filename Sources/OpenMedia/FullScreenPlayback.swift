import AppKit

enum PlaybackPresentation {
    case widgets, hover, banner, manual, preview
}

struct FullScreenPlayback: Codable, Equatable {
    var enabled = true
    var widgets = true
    var hover = true
    var banners = true

    func hides(_ origin: PlaybackPresentation) -> Bool {
        guard enabled else { return false }
        switch origin {
        case .widgets: return widgets
        case .hover: return hover
        case .banner: return banners
        case .manual, .preview: return false
        }
    }

    mutating func setEnabled(_ value: Bool) {
        enabled = value
        if enabled, !widgets, !hover, !banners { self = FullScreenPlayback() }
    }
}

/// Finds displays that show a full-screen Space. Window bounds can't tell:
/// a zoomed window fills the same area once the Dock hides.
@MainActor
final class FullScreenDetector: NSObject {
    private typealias Connection = @convention(c) () -> Int32
    private typealias ManagedSpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    /// The window server's type for full-screen Spaces, tiled ones included.
    private static let fullScreenSpace = 4

    // shortcut: private window server reads verified on macOS 27.2 and 27.3; reverify on new releases.
    // A missing symbol only turns off the Space check.
    private let connection = dlsym(dlopen(nil, RTLD_LAZY), "CGSMainConnectionID").map { unsafeBitCast($0, to: Connection.self) }
    private let managedSpaces = dlsym(dlopen(nil, RTLD_LAZY), "CGSCopyManagedDisplaySpaces")
        .map { unsafeBitCast($0, to: ManagedSpaces.self) }
    private var nextRead = ContinuousClock.now
    private var displays = Set<String>()

    override init() {
        super.init()
        if connection == nil || managedSpaces == nil { AppDiagnostic.record("Full-screen Space check unavailable") }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(invalidate), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil
        )
    }

    @objc private func invalidate() {
        nextRead = .now
    }

    func contains(_ screen: NSScreen) -> Bool {
        if ContinuousClock.now >= nextRead {
            nextRead = .now + .milliseconds(500)
            let managed = connection.flatMap { managedSpaces?($0())?.takeRetainedValue() } as? [[String: Any]]
            displays = Self.fullScreenDisplays(managed ?? [])
        }
        // The identifier only matters while some display is full screen.
        return Self.isFullScreen(
            displays.isEmpty ? nil : Self.identifier(of: screen), among: displays,
            options: NSApplication.shared.currentSystemPresentationOptions,
            active: NSScreen.screens.count == 1 || screen == NSScreen.main
        )
    }

    private static func identifier(of screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }

    static func isFullScreen(
        _ display: String?, among displays: Set<String>, options: NSApplication.PresentationOptions, active: Bool
    ) -> Bool {
        // Apps with their own full-screen mode stay on the desktop Space and hide the menu bar instead.
        // The system-wide auto-hide preference doesn't set these options.
        if active, !options.isDisjoint(with: [.fullScreen, .hideMenuBar, .autoHideMenuBar]) { return true }
        // Displays that share one set of Spaces report as Main.
        return displays.contains("Main") || display.map { displays.contains($0) } == true
    }

    /// Identifiers of the displays whose current Space is full screen, including tiled windows.
    static func fullScreenDisplays(_ managed: [[String: Any]]) -> Set<String> {
        Set(managed.compactMap { display in
            guard (display["Current Space"] as? [String: Any])?["type"] as? Int == fullScreenSpace else { return nil }
            return display["Display Identifier"] as? String
        })
    }
}
