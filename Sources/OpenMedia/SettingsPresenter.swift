import AppKit
import SwiftUI

@MainActor
final class SettingsNavigation: ObservableObject {
    @Published var page: SettingsPage

    init(_ page: SettingsPage = .appearance) { self.page = page }
}

@MainActor
final class SettingsPresenter: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var restoreAccessory = false
    let navigation = SettingsNavigation()

    var isVisible: Bool {
        window?.isVisible ?? false
    }

    func show(_ view: SettingsView, page: SettingsPage? = nil) {
        if view.nativeHUD.restorationRequired || (page == nil && self.window == nil && view.settings.wantsGuard) {
            navigation.page = .input
        } else if let page {
            navigation.page = page
        }
        let window: NSWindow
        if let existing = self.window {
            window = existing
        } else {
            window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 728, height: 580),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered, defer: false
            )
            window.title = "OpenMedia Settings"
            window.delegate = self
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
            window.contentMinSize = NSSize(width: 680, height: 420)
            window.center()
            window.setFrameAutosaveName("OpenMediaSettings")
            self.window = window
        }
        if NSApp.activationPolicy() == .accessory {
            restoreAccessory = NSApp.setActivationPolicy(.regular)
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
    }

    func windowWillClose(_: Notification) {
        window?.contentView = nil
        window = nil
        navigation.page = .appearance
        if restoreAccessory {
            NSApp.setActivationPolicy(.accessory)
            restoreAccessory = false
        }
    }
}
