import AppKit
import PlayerBridge
import SwiftUI

@MainActor
final class NotchHover {
    private var task: Task<Void, Never>?
    private(set) var panel: HUDPanel?
    private var requestedFrame: CGRect?
    /// The strip stays on screen, but its buttons still act on the previous track.
    private var outdated = false

    private struct CoverPress {
        let pid: pid_t?
        let track: PlayingTrack
        let until = ContinuousClock.now + .seconds(2)
    }

    private var coverPress: CoverPress?

    func holdsCover(for player: PlaybackController) -> Bool {
        // A system player can publish the new ID and play state in separate updates.
        guard let press = coverPress else { return false }
        let matches = press.until > .now && player.pid == press.pid && player.track?.confirmsCoverPress(on: press.track) == true
        if !matches { coverPress = nil }
        return matches
    }

    private var policy = HUDScreen.active
    private var dock = false
    private var expand = false
    private var revealedOn: NSScreen?
    private var lastPointer: CGPoint?
    private var pending: (screen: NSScreen, since: ContinuousClock.Instant)?
    private var style = PlayerStyle()
    private var motion = HUDMotion.system
    private var action: (() -> Void)?
    private var openPlayer: (() -> Void)?

    func shouldReveal(over screen: NSScreen?, blocked: Bool, moved: Bool = true, now: ContinuousClock.Instant = .now) -> Bool {
        // The hit area can appear around a resting pointer. That is not a hover until the pointer leaves and returns.
        if !moved, pending == nil, let screen { revealedOn = screen }
        guard let screen, screen != revealedOn, !blocked else {
            pending = nil
            if screen == nil { revealedOn = nil }
            return false
        }
        revealedOn = nil
        guard let pending, pending.screen == screen else {
            pending = (screen, now)
            return false
        }
        guard now - pending.since >= .milliseconds(200) else { return false }
        self.pending = nil
        revealedOn = screen
        return true
    }

    func update(player: PlaybackController, policy: HUDScreen, dock: Bool, expand: Bool, hud: HUDPresenter) {
        self.policy = policy
        style = hud.playerStyle
        motion = hud.motion
        self.dock = dock && (style.leading != .off || style.trailing != .off)
        self.expand = expand
        outdated = true
        guard self.dock || expand else { stop(); return }
        refresh(player: player, hud: hud)
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                self?.refresh(player: player, hud: hud)
            }
        }
    }

    private func refresh(player: PlaybackController, hud: HUDPresenter) {
        let target = policy.screen
        let required = max(style.leading.width, style.trailing.width) + HousingBackground.lip
        let show = dock && (player.track?.playing == true || !style.hidePaused)
        let available = target.flatMap { screen -> CameraHousing? in
            guard show, let housing = hud.cameraHousing(screen), housing.availableSideWidth >= required,
                  !hud.hidden(.widgets, on: screen) else { return nil }
            return housing
        }
        if show, let track = player.track, let target, let housing = available, !hud.coversHousing(on: target) {
            showStrip(player, track: track, housing: housing, hud: hud, screen: target)
        } else {
            hideStrip()
        }
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first {
            guard let housing = hud.cameraHousing($0) else { return false }
            if $0 == target, panel?.isVisible == true {
                if style.slots(around: housing).contains(where: { $0.widget.isCover && $0.frame.contains(pointer) }) { return false }
                return style.frame(around: housing).contains(pointer)
            }
            return housing.rect.insetBy(dx: 0, dy: -2).contains(pointer)
        }
        let blocked = screen.map { hud.coversHousing(on: $0) || hud.hidden(.hover, on: $0) } ?? false
        let moved = lastPointer.map { $0 != pointer } ?? false
        lastPointer = pointer
        if shouldReveal(over: expand ? screen : nil, blocked: blocked, moved: moved), let screen {
            hud.showMedia(player, origin: .hover, on: screen, expanded: true)
        }
    }

    private func showStrip(_ player: PlaybackController, track: PlayingTrack, housing: CameraHousing, hud: HUDPresenter, screen: NSScreen) {
        let frame = style.frame(around: housing)
        // AppKit can round half-point origins. Compare the requested geometry, not the resulting window frame.
        let fits = requestedFrame == frame && panel?.isVisible == true
        let usable = track.allows(.playPause) && !player.waiting
        if fits, !outdated, (action != nil) == usable { return }
        outdated = false
        let content = MediaNotchStrip(player: player, preview: false, gap: housing.rect.size, style: style, motion: motion)
        let strip: HUDPanel
        if fits, let panel, let view = panel.contentView as? NSHostingView<MediaNotchStrip> {
            // Replacing the window for each song would make the notch blink.
            view.rootView = content
            removeButtons()
            strip = panel
        } else {
            hideStrip()
            strip = HUDPanel.cameraPanel()
            strip.contentView = NSHostingView(rootView: content)
            strip.setFrame(frame, display: true)
            strip.orderFrontRegardless()
            panel = strip
            requestedFrame = frame
        }
        openPlayer = { [weak player, weak hud] in
            guard let player, player.track != nil else { return }
            hud?.showMedia(player, origin: .manual, on: screen, expanded: true)
        }
        let expectedPID = player.pid
        action = { [weak self, weak player, weak strip] in
            guard let player, !player.sending, strip?.isVisible == true, player.pid == expectedPID,
                  player.track?.id == track.id, player.track?.playing == track.playing else { return }
            self?.coverPress = CoverPress(pid: expectedPID, track: track)
            player.send(.playPause)
        }
        if !usable { action = nil }
        for (widget, area) in style.slots(around: housing) {
            if widget.isCover, action == nil { continue }
            let label = widget.isCover ? (track.playing ? "Pause" : "Play") : "Show Now Playing"
            addButton(to: strip, frame: area, label: label, cover: widget.isCover)
        }
    }

    private func addButton(to strip: HUDPanel, frame: CGRect, label: String, cover: Bool) {
        let hit = HUDPanel.cameraPanel()
        hit.ignoresMouseEvents = false
        // A fully transparent window passes mouse clicks through on macOS.
        hit.backgroundColor = NSColor.black.withAlphaComponent(0.01)
        let button = NSButton(title: label, target: self, action: cover ? #selector(pressCover) : #selector(pressBars))
        button.isTransparent = true
        button.setAccessibilityLabel(label)
        button.toolTip = label
        hit.contentView = button
        hit.setFrame(frame, display: false)
        strip.addChildWindow(hit, ordered: .above)
        hit.orderFrontRegardless()
    }

    @objc private func pressCover(_ sender: NSButton) {
        guard let panel, sender.window?.parent === panel else { return }
        action?()
    }

    @objc private func pressBars(_ sender: NSButton) {
        guard let panel, sender.window?.parent === panel else { return }
        openPlayer?()
    }

    func hideStrip() {
        guard let panel else { return }
        action = nil
        openPlayer = nil
        requestedFrame = nil
        removeButtons()
        panel.orderOut(nil)
        self.panel = nil
    }

    private func removeButtons() {
        for child in panel?.childWindows ?? [] {
            child.orderOut(nil)
            panel?.removeChildWindow(child)
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        revealedOn = nil
        lastPointer = nil
        pending = nil
        coverPress = nil
        hideStrip()
    }

    static func region(left: CGRect?, right: CGRect?) -> CGRect? {
        CameraHousing(left: left, right: right)?.rect.insetBy(dx: 0, dy: -2)
    }
}
