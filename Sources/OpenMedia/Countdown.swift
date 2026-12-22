/// Runs one action after a delay. Starting again replaces the pending action.
@MainActor
final class Countdown {
    private var task: Task<Void, Never>?
    var running: Bool { task != nil }

    func start(_ delay: Duration, _ action: @escaping @MainActor () -> Void) {
        cancel()
        task = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, !Task.isCancelled else { return }
            task = nil
            action()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}
