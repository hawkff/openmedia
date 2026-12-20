import SwiftUI

struct OutputControls: View {
    @ObservedObject var controller: AudioController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(controller.snapshot?.deviceName ?? "Audio output", systemImage: controller.snapshot?.symbol ?? "speaker.fill")
                    .font(.headline).lineLimit(2)
                Spacer()
                if let snapshot = controller.snapshot {
                    Text("Mute").accessibilityHidden(true)
                    Toggle("Mute", isOn: Binding(get: { snapshot.isMuted ?? false }, set: { muted in
                        guard controller.snapshot?.deviceID == snapshot.deviceID else { return }
                        controller.setMuted(muted)
                    }))
                    .toggleStyle(.switch).labelsHidden().disabled(!snapshot.canSetMute || controller.requiresRefresh).fixedSize()
                }
            }
            if let snapshot = controller.snapshot {
                LevelSlider(
                    label: "Output volume",
                    percentage: snapshot.percentage,
                    value: Binding(get: { snapshot.volume ?? 0 }, set: { value in
                        guard controller.snapshot?.deviceID == snapshot.deviceID else { return }
                        controller.setVolume(value)
                    })
                )
                .disabled(!snapshot.canSetVolume || controller.requiresRefresh)
                if !snapshot.canSetVolume {
                    Text("Use this output's own volume controls.").settingsNote()
                }
            }
            if let error = controller.errorMessage {
                Text(error).settingsNote().accessibilityLabel("Audio error: \(error)")
            }
            HStack {
                Button("Refresh output") { controller.retry() }
                Spacer()
                Button("Preview volume") { controller.preview() }
            }
        }
    }
}

struct LevelSlider: View {
    let label: String
    let percentage: Int?
    @Binding var value: Double

    var body: some View {
        HStack(spacing: 12) {
            Slider(value: $value, in: 0 ... 1)
                .labelsHidden()
                .disabled(percentage == nil)
                .accessibilityLabel(label)
                .accessibilityValue(percentage.map { "\($0) percent" } ?? "Unavailable")
            Text(percentage.map { "\($0)%" } ?? "Unavailable")
                .monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 42, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }
}
