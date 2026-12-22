import AppKit
import PlayerBridge

enum StatusMenuCommand: Int {
    case mute = 1, playPause, input, sound, settings, updates, quit, player
}

@MainActor
final class StatusMenuController: NSObject, NSMenuDelegate {
    private(set) var statusItem: NSStatusItem?
    let menu = NSMenu(title: "OpenMedia")
    private let audio: AudioController
    private let playback: PlaybackController
    private let inputWarning: () -> String?
    private let onSettings: (SettingsPage?) -> Void
    private let onQuit: () -> Void
    private weak var preferences: AppSettings?
    #if DEBUG
        var onMenuOpen: (() -> Void)?
    #endif

    init(
        audio: AudioController, playback: PlaybackController, inputWarning: @escaping () -> String?,
        settings: @escaping (SettingsPage?) -> Void, quit: @escaping () -> Void
    ) {
        self.audio = audio
        self.playback = playback
        self.inputWarning = inputWarning
        onSettings = settings
        onQuit = quit
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
        addAppCommands(to: menu)
    }

    @discardableResult
    func install(preferences: AppSettings? = nil) -> Bool {
        guard statusItem == nil else { return true }
        self.preferences = preferences
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = item.button else {
            NSStatusBar.system.removeStatusItem(item)
            return false
        }
        button.image = Self.waveformIcon()
        button.toolTip = "OpenMedia"
        button.setAccessibilityLabel("OpenMedia menu")
        item.menu = menu
        statusItem = item

        let main = NSMenu()
        let application = NSMenuItem(title: "OpenMedia", action: nil, keyEquivalent: "")
        let commands = NSMenu(title: "OpenMedia")
        addAppCommands(to: commands)
        application.submenu = commands
        main.addItem(application)
        let window = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
        let windowCommands = NSMenu(title: "Window")
        windowCommands.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.submenu = windowCommands
        main.addItem(window)
        NSApplication.shared.mainMenu = main
        return true
    }

    private static func waveformIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 16), flipped: false) { _ in
            NSColor.black.setFill()
            for (index, height) in [6, 14, 9, 16, 6].enumerated() {
                let rect = NSRect(x: index * 4, y: (16 - height) / 3, width: 2, height: height)
                NSBezierPath(roundedRect: rect, xRadius: 1, yRadius: 1).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "OpenMedia"
        return image
    }

    func stop() {
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
        }
        statusItem = nil
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if let warning = inputWarning() {
            add(.input, warning, symbol: "exclamationmark.triangle", to: menu) { [weak self] in self?.openSettings(.input) }
        }
        if audio.requiresRefresh || audio.errorMessage != nil {
            add(.sound, "Check Audio Output…", symbol: "speaker.badge.exclamationmark", to: menu) { [weak self] in self?.openSettings(.audio) }
        } else if let output = audio.snapshot, output.canSetMute, let muted = output.isMuted {
            let device = output.deviceID
            let symbol = muted ? "speaker.wave.2" : "speaker.slash"
            add(.mute, muted ? "Unmute" : "Mute", symbol: symbol, to: menu) { [weak audio] in
                guard let audio, audio.snapshot?.deviceID == device, audio.snapshot?.isMuted == muted,
                      audio.errorMessage == nil else { return }
                audio.setMuted(!muted)
            }
        }
        addPlaybackCommands(to: menu)
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        addAppCommands(to: menu)
    }

    /// The menu offers transport and attention links only. Feature switches belong in Settings.
    private func addPlaybackCommands(to menu: NSMenu) {
        if let track = playback.track, let pid = playback.pid, track.allows(.playPause), !playback.sending, !playback.waiting {
            let (id, playing) = (track.id, track.playing)
            add(.playPause, playing ? "Pause" : "Play", symbol: playing ? "pause.fill" : "play.fill", to: menu) { [weak playback] in
                guard let playback, playback.pid == pid, playback.track?.id == id, playback.track?.playing == playing else { return }
                playback.send(.playPause)
            }
        }
        if preferences?.unavailablePlayerPreset == true {
            add(.player, "Choose Playback App…", symbol: "music.note", to: menu) { [weak self] in self?.openSettings(.player) }
        }
    }

    #if DEBUG
        func menuWillOpen(_: NSMenu) {
            onMenuOpen?()
        }
    #endif

    private func openSettings(_ page: SettingsPage? = nil) {
        DispatchQueue.main.async { [weak self] in self?.onSettings(page) }
    }

    private func addAppCommands(to menu: NSMenu) {
        add(.settings, "Settings…", key: ",", symbol: "gearshape", to: menu) { [weak self] in self?.openSettings() }
        let checker = UpdateChecker.shared
        add(.updates, checker.checking ? "Checking for Updates…" : "Check for Updates…", to: menu) { checker.check() }
        menu.items.last?.isEnabled = !checker.checking
        menu.addItem(.separator())
        add(.quit, "Quit OpenMedia", key: "q", to: menu) { [weak self] in self?.onQuit() }
    }

    private typealias Action = @MainActor () -> Void

    private func add(
        _ command: StatusMenuCommand, _ title: String, key: String = "", symbol: String? = nil, to menu: NSMenu,
        action: @escaping Action
    ) {
        let item = NSMenuItem(title: title, action: #selector(performCommand), keyEquivalent: key)
        item.target = self
        item.tag = command.rawValue
        item.representedObject = action
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        menu.addItem(item)
    }

    @objc private func performCommand(_ sender: NSMenuItem) {
        (sender.representedObject as? Action)?()
    }
}
