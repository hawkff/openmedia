import KeyboardBacklight
import SwiftUI

@MainActor
final class KeyboardController: ObservableObject {
    @Published private(set) var value: Double?
    @Published private(set) var error: String?
    var present: (Double, Bool) -> Void = { _, _ in }
    private let read: () throws -> Double
    private let write: (Double) throws -> Void

    convenience init() {
        let adapter = OMKeyboardBacklight()
        self.init(read: { try adapter.level().doubleValue }, write: { try adapter.setLevel(Float($0)) })
    }

    init(read: @escaping () throws -> Double, write: @escaping (Double) throws -> Void) {
        self.read = read
        self.write = write
    }

    func refresh() {
        do {
            let level = try read()
            guard level.isFinite, (0 ... 1).contains(level) else {
                value = nil
                error = "The keyboard returned an invalid brightness level."
                return
            }
            value = level
            error = nil
        } catch {
            value = nil
            self.error = error.localizedDescription
        }
    }

    func set(_ requested: Double) {
        guard value != nil, requested.isFinite else { return }
        do {
            try write(min(1, max(0, requested)))
            refresh()
            if let value {
                present(value, false)
            }
        } catch {
            value = nil
            self.error = error.localizedDescription
        }
    }

    /// Reads first, because macOS and other apps can change the level too.
    func step(_ amount: Double) {
        refresh()
        if let value { set(value + amount) }
    }

    func preview() {
        present(value ?? 0.5, true)
    }
}

struct KeyboardSection: View {
    @ObservedObject var keyboard: KeyboardController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Built-in keyboard", systemImage: "light.max").font(.headline)
            LevelSlider(
                label: "Keyboard brightness", percentage: keyboard.value.map { Int(($0 * 100).rounded()) },
                value: Binding(get: { keyboard.value ?? 0 }, set: { keyboard.set($0) })
            )
            if let error = keyboard.error {
                Text(error).font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Button("Refresh keyboard") { keyboard.refresh() }
                Spacer()
                Button("Preview keyboard light") { keyboard.preview() }
            }
        }
        .onAppear { keyboard.refresh() }
    }
}
