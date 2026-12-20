import AppKit
import Combine
import Security

@MainActor
final class ExternalFeedback: NSObject, ObservableObject {
    @Published private(set) var status = ""
    var received: ((InputSource, ExternalAdjustment) -> Void)?
    private var sources = Set<InputSource>()
    private var child: Process?
    private var verification: Task<Void, Never>?
    private var reader: Task<Void, Never>?
    private var line = Data()
    private var overflow = false
    private static let lunarID = InputSource.lunar.apps[0]

    func select(_ requested: Set<InputSource>) {
        let listeners = requested.intersection([.betterDisplay, .lunar])
        guard listeners != sources else { return }
        stop()
        sources = listeners
        if sources.contains(.betterDisplay) {
            for app in InputSource.betterDisplay.apps {
                DistributedNotificationCenter.default().addObserver(
                    self, selector: #selector(feedback(_:)), name: .init(app + ".osd"), object: nil
                )
            }
        }
        if sources.contains(.lunar) { connectLunar() }
    }

    @objc private func feedback(_ notification: Notification) {
        guard sources.contains(.betterDisplay), let json = notification.object as? String,
              let update = ExternalAdjustment.betterDisplay(json) else { return }
        received?(.betterDisplay, update)
    }

    func connectLunar() {
        guard sources.contains(.lunar), child == nil, verification == nil else { return }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.lunarID).first,
              let url = app.bundleURL, let executable = Bundle(url: url)?.executableURL
        else {
            status = "Open Lunar, enable its local CLI server, then reconnect."
            return
        }
        status = "Checking the Lunar application…"
        verification = Task { [weak self] in
            let trusted = await Task.detached(priority: .utility) { Self.isOfficialLunar(url) }.value
            guard let self, !Task.isCancelled else { return }
            verification = nil
            guard trusted, !app.isTerminated else {
                status = "Open the signed Lunar app and reconnect."
                return
            }
            startListener(executable)
        }
    }

    private func startListener(_ executable: URL) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = executable
        process.arguments = ["@", "listen", "--json", "--only-user-adjustments", "--remote", "--host", "127.0.0.1"]
        process.environment = ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin"]
        process.standardOutput = pipe
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            status = "Could not start the Lunar listener."
            return
        }
        child = process
        status = "Listening for user adjustments in Lunar."
        let handle = pipe.fileHandleForReading
        reader = Task.detached(priority: .utility) { [weak self] in
            defer { try? handle.close() }
            while !Task.isCancelled, let bytes = try? handle.read(upToCount: 4096), !bytes.isEmpty {
                await self?.consume(bytes, from: process)
            }
            await self?.ended(process)
        }
    }

    private nonisolated static func isOfficialLunar(_ url: URL) -> Bool {
        var code: SecStaticCode?
        var rule: SecRequirement?
        let requirement = "anchor apple generic and identifier \"fyi.lunar.Lunar\" and certificate leaf[subject.OU] = \"RDDXV84A73\""
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(requirement as CFString, [], &rule) == errSecSuccess, let rule else { return false }
        return SecStaticCodeCheckValidity(code, [], rule) == errSecSuccess
    }

    private func consume(_ bytes: Data, from process: Process) {
        guard child === process else { return }
        for byte in bytes {
            if byte == 10 {
                if !overflow, let update = ExternalAdjustment.lunar(line) {
                    received?(.lunar, update)
                }
                line.removeAll(keepingCapacity: true)
                overflow = false
            } else if line.count < 4096 {
                line.append(byte)
            } else {
                overflow = true
            }
        }
    }

    private func ended(_ process: Process) {
        guard child === process else { return }
        releaseListener()
        status = "Lunar listener stopped. Check its local CLI server and reconnect."
    }

    private func releaseListener() {
        reader?.cancel()
        reader = nil
        if let child, child.isRunning {
            child.terminate()
        }
        child = nil
        line.removeAll()
        overflow = false
    }

    func stop() {
        DistributedNotificationCenter.default().removeObserver(self)
        verification?.cancel()
        verification = nil
        releaseListener()
        sources.removeAll()
        status = ""
    }
}
