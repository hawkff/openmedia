import Combine
import Foundation
import OpenMediaCore

enum VolumeFeedback {
    case change, preview, upperLimit
}

@MainActor
final class AudioController: ObservableObject {
    @Published private(set) var snapshot: AudioSnapshot?
    @Published private(set) var errorMessage: String?
    @Published private(set) var requiresRefresh = false

    private let backend: any AudioBackend
    private let present: (AudioSnapshot, VolumeFeedback) -> Void
    private var running = false
    private var pendingUnmuteDevice: UInt32?
    var observeSystemChanges = false

    init(backend: any AudioBackend, present: @escaping (AudioSnapshot, VolumeFeedback) -> Void) {
        self.backend = backend
        self.present = present
    }

    func start() {
        guard !running else { return }
        running = true
        do {
            try backend.start { [weak self] in
                guard let self, running else { return }
                reload(reveal: observeSystemChanges)
            }
            reload(reveal: false)
        } catch {
            backend.stop()
            running = false
            snapshot = nil
            if !requiresRefresh {
                errorMessage = error.localizedDescription
            }
        }
    }

    func stop() {
        pendingUnmuteDevice = nil
        running = false
        backend.stop()
    }

    func retry() {
        stop()
        start()
        if snapshot != nil {
            requiresRefresh = false
            errorMessage = nil
        }
    }

    func directAction(for key: LevelKey) -> LevelKeyFilter.Action? {
        guard running, !requiresRefresh, errorMessage == nil, key.group == .sound, let snapshot else { return nil }
        if key == .mute {
            guard snapshot.canSetMute, snapshot.isMuted != nil else { return nil }
        } else {
            guard snapshot.canSetVolume, snapshot.volume != nil, snapshot.isMuted != true || snapshot.canSetMute else { return nil }
        }
        let device = snapshot.deviceID
        return { [weak self] step in
            self?.adjust(key, step: step, device: device)
        }
    }

    private func adjust(_ key: LevelKey, step: Double, device: UInt32) {
        guard running, !requiresRefresh, errorMessage == nil else { return }
        reload(reveal: false)
        guard let current = snapshot, current.deviceID == device else { return }
        if key == .mute {
            if let muted = current.isMuted { setMuted(!muted) }
            return
        }
        guard let volume = current.volume, current.canSetVolume, current.isMuted != true || current.canSetMute else { return }
        let level = min(1, max(0, volume + step))
        if level != volume {
            setVolume(level, direct: true)
        } else if current.canSetMute, let muted = current.isMuted, muted != (level == 0) {
            setMuted(level == 0)
        } else {
            present(current, key == .louder && step > 0 && volume == 1 ? .upperLimit : .change)
        }
    }

    func setVolume(_ value: Double, direct: Bool = false) {
        guard running, !requiresRefresh, let snapshot, snapshot.canSetVolume else { return }
        do {
            let value = try VolumeMath.bounded(value)
            let device = snapshot.deviceID
            try backend.setVolume(value, expectedDevice: device)
            var current = try backend.read()
            guard current.deviceID == device else { throw AudioFailure.outputChanged }
            // Some outputs still produce sound at their lowest gain.
            let silence = current.percentage == 0 || (value * 100).rounded() == 0
            let fromZero = snapshot.percentage == 0 || pendingUnmuteDevice == device
            let canResume = current.percentage != nil && (direct || fromZero)
            if silence { pendingUnmuteDevice = nil }
            if current.canSetMute, let muted = current.isMuted, muted != silence, silence || canResume {
                // A failed unmute leaves a nonzero reading. Only another adjustment may retry it.
                if !silence, fromZero { pendingUnmuteDevice = device }
                try backend.setMuted(silence, expectedDevice: device)
                current = try backend.read()
                guard current.deviceID == device else { throw AudioFailure.outputChanged }
            }
            publish(current, reveal: true)
        } catch {
            if error as? VolumeError == .rollbackFailed {
                requiresRefresh = true
            }
            reload(reveal: false)
            errorMessage = message(error)
        }
    }

    func setMuted(_ muted: Bool) {
        pendingUnmuteDevice = nil
        guard running, !requiresRefresh, let snapshot, snapshot.canSetMute else { return }
        do {
            try backend.setMuted(muted, expectedDevice: snapshot.deviceID)
            reload(reveal: true)
        } catch {
            reload(reveal: false)
            errorMessage = message(error)
        }
    }

    func preview() {
        present(snapshot ?? .preview, .preview)
    }

    private func publish(_ current: AudioSnapshot, reveal: Bool) {
        let previous = snapshot
        if current.deviceID != pendingUnmuteDevice || current.isMuted != true { pendingUnmuteDevice = nil }
        snapshot = current
        if !requiresRefresh {
            errorMessage = nil
        }
        if reveal, previous != nil, previous != current {
            present(current, .change)
        }
    }

    private func reload(reveal: Bool) {
        do {
            try publish(backend.read(), reveal: reveal)
        } catch {
            pendingUnmuteDevice = nil
            snapshot = nil
            if !requiresRefresh {
                errorMessage = message(error)
            }
        }
    }

    private func message(_ error: Error) -> String {
        if let error = error as? VolumeError {
            switch error {
            case .nonFinite: return "Enter a finite volume value."
            case .invalidChannels: return "The device returned invalid volume controls."
            case .rollbackFailed:
                return "The volume change failed and could not be fully restored. Refresh the output before retrying."
            }
        }
        return error.localizedDescription
    }
}
