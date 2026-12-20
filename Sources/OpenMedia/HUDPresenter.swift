import AppKit
import OpenMediaCore
import SwiftUI

@MainActor
final class HUDPresenter {
    private(set) var panel: HUDPanel?
    let cameraHousing: (NSScreen) -> CameraHousing?
    private var hideTask: Task<Void, Never>?
    var duration = 1.3
    var position = HUDPosition.bottom
    var style = HUDStyle.classic
    var motion = HUDMotion.system

    private var reduceMotion: Bool {
        motion.isReduced(system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    var screenPolicy = HUDScreen.active
    var glass = false
    var notchLayout = NotchLayout.below
    var notchThickness = NotchLayout.defaultThickness
    var notchPercentage = false
    var mediaDuration = 2.0
    var playerStyle = PlayerStyle()
    var willCoverCamera: (() -> Void)?
    private(set) var cameraCap: HUDPanel?
    var fitMediaWidth = false
    var fullScreenPlayback = FullScreenPlayback()
    lazy var isFullScreen: @MainActor (NSScreen) -> Bool = FullScreenDetector().contains
    private var mediaOrigin = PlaybackPresentation.manual
    private var mediaWatch: Task<Void, Never>?
    private var showingMedia = false
    private var mediaExpanded = false
    private var liveMediaDelay: Double?
    private var presentation = UUID()

    init(cameraHousing: @escaping (NSScreen) -> CameraHousing? = { $0.cameraHousing }) {
        self.cameraHousing = cameraHousing
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func coversHousing(on screen: NSScreen) -> Bool {
        isVisible && panel?.attachesToHousing == true && panel?.screen == screen
    }

    func show(_ snapshot: AudioSnapshot, feedback: VolumeFeedback) {
        let stretch = feedback == .upperLimit && !reduceMotion
        showLevel(HUDView(snapshot: snapshot, isPreview: feedback == .preview), on: screenPolicy.screen, stretch: stretch)
    }

    func showExternal(_ adjustment: ExternalAdjustment) {
        let target: NSScreen? = if let id = adjustment.displayID {
            NSScreen.screens.first {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
            }
        } else {
            screenPolicy.screen
        }
        guard let target else { return }
        showLevel(HUDView(external: adjustment, display: target.localizedName), on: target)
    }

    func showKeyboard(_ value: Double, isPreview: Bool) {
        guard value.isFinite, (0 ... 1).contains(value) else { return }
        showLevel(HUDView(keyboard: value, isPreview: isPreview), on: screenPolicy.screen)
    }

    func showBrightness(_ snapshot: BrightnessSnapshot, isPreview: Bool) {
        let screen = isPreview ? screenPolicy.screen : NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == snapshot.target.id.displayID
        }
        guard let screen else { return }
        showLevel(HUDView(brightness: snapshot, isPreview: isPreview), on: screen)
    }

    private func showLevel(_ meter: HUDView, on screen: NSScreen?, stretch: Bool = false) {
        guard let screen else { return }
        var content = meter
        content.style = style
        content.motion = motion
        content.position = position
        content.glass = glass
        content.notchLayout = notchLayout
        content.notchThickness = notchThickness
        content.showMeterPercentage = notchPercentage
        content.housing = style == .notch ? cameraHousing(screen) : nil
        let popup = LevelPopup(meter: content, limitPress: stretch ? UUID() : nil)
        show(popup, on: screen, housing: content.housing)
    }

    func showAlert(_ alert: DeviceAlert, design: AlertDesign) {
        guard let screen = screenPolicy.screen else { return }
        let housing = style == .notch ? cameraHousing(screen) : nil
        let content = DeviceAlertView(alert: alert, design: design, housing: housing, style: style, glass: glass, layout: notchLayout)
        show(content, on: screen, housing: housing, delay: alert.duration.seconds)
        if let panel, NSWorkspace.shared.isVoiceOverEnabled {
            NSAccessibility.post(
                element: panel, notification: .announcementRequested,
                userInfo: [.announcement: alert.announcement, .priority: NSAccessibilityPriorityLevel.medium.rawValue]
            )
        }
    }

    func showMedia(
        _ player: PlaybackController, origin: PlaybackPresentation = .manual, on hovered: NSScreen? = nil,
        seconds: Double? = nil, expanded: Bool? = nil
    ) {
        let preview = origin == .preview
        guard let screen = hovered ?? screenPolicy.screen, preview || player.track != nil, !hidden(origin, on: screen) else { return }
        mediaOrigin = origin
        let token = UUID()
        let delay = seconds ?? mediaDuration
        let housing = style == .notch ? cameraHousing(screen) : nil
        mediaExpanded = expanded ?? (showingMedia && mediaExpanded && liveMediaDelay != nil && !preview)
        let close: () -> Void = { [weak self] in
            guard let self, presentation == token else { return }
            stopMedia()
        }
        let card = Group {
            if housing != nil, !mediaExpanded {
                CompactMediaPopup(player: player, preview: preview, expand: { [weak self] in
                    guard let self, presentation == token else { return }
                    showMedia(player, origin: preview ? .preview : .manual, on: screen, seconds: delay, expanded: true)
                }, close: close)
            } else {
                MediaPopup(player: player, preview: preview, close: close, style: playerStyle, motion: motion)
                    .padding(.horizontal, 14).padding(.vertical, 12)
            }
        }
        let minimum: CGFloat = housing != nil && !mediaExpanded ? 240 : 300
        let width = fitMediaWidth ? min(500, max(minimum, NSHostingView(rootView: card.fixedSize()).fittingSize.width)) : 360
        let content = card
            .frame(width: min(max(width, housing?.rect.width ?? 0), screen.frame.width))
            .modifier(HUDBackground(style: style, glass: glass, attached: housing != nil, playerBody: true))
            .onHover { [weak self] hovering in
                guard let self, presentation == token else { return }
                if hovering {
                    hideTask?.cancel()
                } else {
                    scheduleHide(delay)
                }
            }
        show(content, on: screen, housing: housing, media: true, token: token, delay: delay)
        liveMediaDelay = preview ? nil : delay
        if origin == .hover || origin == .banner { watchFullScreen(on: screen, token: token) }
        if panel?.frame.contains(NSEvent.mouseLocation) == true {
            hideTask?.cancel()
        }
    }

    func refreshMediaWidth(_ player: PlaybackController) {
        guard fitMediaWidth, showingMedia, let liveMediaDelay, let screen = panel?.screen else { return }
        showMedia(player, origin: mediaOrigin, on: screen, seconds: liveMediaDelay)
    }

    func stopMedia() {
        if showingMedia {
            stop()
        }
    }

    private func show<Content: View>(
        _ content: Content, on screen: NSScreen, housing: CameraHousing?,
        media: Bool = false, token: UUID = UUID(), delay: Double? = nil
    ) {
        hideTask?.cancel()
        mediaWatch?.cancel()
        presentation = token
        showingMedia = media
        let panel = panel ?? makePanel()
        self.panel = panel
        let view: NSHostingView<Content>
        if !media, panel.isVisible, let current = panel.contentView as? NSHostingView<Content> {
            current.rootView = content
            view = current
        } else {
            view = NSHostingView(rootView: content)
        }
        let size = view.fittingSize
        let replacing = panel.contentView !== view
        if replacing {
            panel.ignoresMouseEvents = !media
            panel.contentView = view
        }
        if housing != nil { willCoverCamera?() }
        if panel.attachesToHousing != (housing != nil) { panel.attachesToHousing = housing != nil }
        // Reserve space outside the resting meter so the window doesn't clip the rebound.
        let margin = (content as? LevelPopup)?.stretchMargin ?? .zero
        let resting = NSSize(width: size.width - 2 * margin.width, height: size.height - 2 * margin.height)
        let target = frame(for: resting, on: screen, housing: housing, media: media)
            .insetBy(dx: -margin.width, dy: -margin.height)
        if panel.frame != target { panel.setFrame(target, display: true) }
        if media, let housing {
            let cap = cameraCap ?? HUDPanel.cameraPanel()
            if cameraCap == nil {
                cap.contentView = NSHostingView(rootView: HousingBackground(flatBottom: true).fill(.black))
                cameraCap = cap
            }
            let capSize = CGSize(width: target.width + 2 * HousingBackground.lip, height: housing.rect.height)
            cap.setFrame(CGRect(origin: housing.origin(for: capSize), size: capSize), display: true)
            cap.orderFrontRegardless()
        } else {
            cameraCap?.orderOut(nil)
        }
        if media, housing == nil, !panel.isVisible, !reduceMotion {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                panel.animator().alphaValue = 1
            }
        } else if replacing || !panel.isVisible {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
        scheduleHide(delay ?? duration)
    }
}

extension HUDPresenter {
    func hidden(_ origin: PlaybackPresentation, on screen: NSScreen) -> Bool {
        fullScreenPlayback.hides(origin) && isFullScreen(screen)
    }

    private func watchFullScreen(on screen: NSScreen, token: UUID) {
        mediaWatch = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                guard let self, presentation == token else { return }
                if hidden(mediaOrigin, on: screen) {
                    stopMedia()
                    return
                }
            }
        }
    }

    private func frame(for size: NSSize, on screen: NSScreen, housing: CameraHousing?, media: Bool) -> NSRect {
        if let housing {
            // The interactive window must not cover the menu items beside the camera.
            let anchor = housing.origin(for: size)
            let origin = NSPoint(x: anchor.x, y: anchor.y - (media ? housing.rect.height : 0))
            return NSRect(origin: origin, size: size)
        }
        let visible = screen.visibleFrame
        let y: CGFloat
        if style == .notch {
            y = min(visible.maxY, screen.frame.maxY - screen.safeAreaInsets.top) - size.height
        } else if media {
            // Side and corner placements are for level meters, not the player.
            switch position {
            case .center: y = visible.midY - size.height / 2
            case .top: y = visible.maxY - size.height - 32
            default: y = visible.minY + 64
            }
        } else {
            return position.levelFrame(size: size, screen: screen.frame, visible: visible, style: style)
        }
        return NSRect(origin: NSPoint(x: visible.midX - size.width / 2, y: y), size: size)
    }

    private var hoveringCamera: Bool {
        showingMedia && panel?.attachesToHousing == true && cameraCap?.frame.contains(NSEvent.mouseLocation) == true
    }

    private func scheduleHide(_ duration: Double) {
        hideTask?.cancel()
        let delay = duration.isFinite ? min(5, max(0.5, duration)) : 1.3
        let token = presentation
        let animateExit = !showingMedia && !reduceMotion
        let deadline = ContinuousClock.now + .seconds(delay)
        hideTask = Task { [weak self] in
            do {
                if animateExit {
                    let start = deadline - .seconds(LevelPopup.exitDuration) - .milliseconds(20)
                    try await Task.sleep(until: start, tolerance: .milliseconds(5))
                    guard self?.presentation == token, !Task.isCancelled else { return }
                    let view = self?.panel?.contentView as? NSHostingView<LevelPopup>
                    view?.rootView.dismissing = true
                }
                try await Task.sleep(until: deadline, tolerance: .milliseconds(5))
            } catch {
                return
            }
            guard !Task.isCancelled, let self, presentation == token else { return }
            if hoveringCamera {
                scheduleHide(duration)
            } else {
                stop()
            }
        }
    }

    func stop() {
        presentation = UUID()
        showingMedia = false
        mediaWatch?.cancel()
        mediaWatch = nil
        mediaExpanded = false
        liveMediaDelay = nil
        hideTask?.cancel()
        hideTask = nil
        panel?.orderOut(nil)
        cameraCap?.orderOut(nil)
    }

    private func makePanel() -> HUDPanel {
        let panel = HUDPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true
        )
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }
}
