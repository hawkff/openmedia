import AppKit
import Combine
import OpenMediaCore

@MainActor
final class BrightnessController: ObservableObject {
    @Published private(set) var targets: [DisplayTarget] = []
    @Published private(set) var selected: DisplayIdentity?
    @Published private(set) var snapshot: BrightnessSnapshot?
    @Published private(set) var errorMessage: String?

    private let backend: any BrightnessBackend
    private let present: (BrightnessSnapshot, Bool) -> Void
    private var running = false
    private var visibleClients = 0
    private var observeSystemChanges = false
    private var direct = false
    private let preferredDisplayUUID: String?
    private let selectionChanged: (DisplayIdentity?) -> Void
    private var initialized = false
    private var writeErrorMessage: String?
    private var observer: NSObjectProtocol?
    private var pollTask: Task<Void, Never>?

    init(
        backend: any BrightnessBackend, preferredDisplayUUID: String? = nil,
        selectionChanged: @escaping (DisplayIdentity?) -> Void = { _ in },
        present: @escaping (BrightnessSnapshot, Bool) -> Void
    ) {
        self.backend = backend
        self.preferredDisplayUUID = preferredDisplayUUID
        self.selectionChanged = selectionChanged
        self.present = present
    }

    func beginUpdates() {
        visibleClients += 1
        start()
    }

    func endUpdates() {
        visibleClients = max(0, visibleClients - 1)
        if visibleClients == 0, !observeSystemChanges, !direct {
            stop()
        }
    }

    func setSystemObservation(_ enabled: Bool, direct: Bool = false) {
        self.direct = direct
        if observeSystemChanges != enabled, running {
            stop()
        }
        observeSystemChanges = enabled
        if enabled || direct || visibleClients > 0 {
            start()
        } else {
            stop()
        }
    }

    func start() {
        guard !running else { return }
        running = true
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, running else { return }
                refresh()
            }
        }
        refresh()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: self?.observeSystemChanges == true ? 100_000_000 : 1_000_000_000)
                } catch {
                    return
                }
                guard let self, running, !Task.isCancelled else { return }
                refresh(systemChange: observeSystemChanges)
            }
        }
    }

    func stop() {
        running = false
        pollTask?.cancel()
        pollTask = nil
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        observer = nil
    }

    func select(_ identity: DisplayIdentity?) {
        guard running else { return }
        selected = identity
        writeErrorMessage = nil
        errorMessage = nil
        refresh()
        selectionChanged(selected)
    }

    func retry() {
        guard running else { return }
        writeErrorMessage = nil
        errorMessage = nil
        refresh()
    }

    func directAction() -> LevelKeyFilter.Action? {
        guard running, direct, errorMessage == nil, let target = snapshot?.target.id else { return nil }
        return { [weak self] step in
            guard let self, running, direct, selected == target, errorMessage == nil else { return }
            refresh()
            guard let current = snapshot, current.target.id == target else { return }
            setBrightness(current.value + step, expectedDisplay: target)
        }
    }

    func setBrightness(_ value: Double, expectedDisplay: DisplayIdentity) {
        guard running, selected == expectedDisplay, snapshot?.target.id == expectedDisplay else { return }
        guard value.isFinite else {
            errorMessage = BrightnessError.invalidInput.localizedDescription
            return
        }
        do {
            try backend.setBrightness(min(1, max(0, value)), expectedDisplay: expectedDisplay)
            writeErrorMessage = nil
            errorMessage = nil
            refresh(reveal: true)
        } catch {
            refresh()
            writeErrorMessage = error.localizedDescription
            errorMessage = writeErrorMessage
        }
    }

    func preview() {
        present(snapshot ?? .preview, true)
    }

    private func refresh(reveal: Bool = false, systemChange: Bool = false) {
        guard running else { return }
        targets = backend.displays()
        if !initialized {
            initialized = true
            if let preferredDisplayUUID {
                selected = targets.first(where: { $0.id.uuid == preferredDisplayUUID })?.id
            } else {
                selected = targets.first?.id
            }
        }
        guard let selected else {
            snapshot = nil
            errorMessage = targets.isEmpty ? "No identifiable display is connected." : "Choose a display."
            return
        }
        guard let target = targets.first(where: { $0.id == selected }) else {
            self.selected = nil
            snapshot = nil
            errorMessage = BrightnessError.displayChanged.localizedDescription
            return
        }
        do {
            let previous = snapshot
            let current = try backend.read(target)
            guard current.target.id == selected, current.percentage != nil else {
                throw BrightnessError.invalidReading
            }
            snapshot = current
            errorMessage = writeErrorMessage
            if reveal || (systemChange && previous?.target.id == current.target.id && previous?.value != current.value) {
                present(current, false)
            }
        } catch {
            snapshot = nil
            errorMessage = error.localizedDescription
        }
    }
}
