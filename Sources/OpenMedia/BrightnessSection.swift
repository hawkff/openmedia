import OpenMediaCore
import SwiftUI

struct BrightnessSection: View {
    @ObservedObject var controller: BrightnessController

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Display brightness", systemImage: "sun.max.fill")
                .font(.headline)
            Picker(
                "Display",
                selection: Binding(
                    get: { controller.selected },
                    set: { controller.select($0) }
                )
            ) {
                Text("Choose a display").tag(DisplayIdentity?.none)
                ForEach(controller.targets) { target in
                    Text(target.name).tag(Optional(target.id))
                }
            }
            .disabled(controller.targets.isEmpty)

            let snapshot = controller.snapshot
            LevelSlider(label: "Display brightness", percentage: snapshot?.percentage, value: Binding(
                get: { snapshot?.value ?? 0 },
                set: { value in
                    if let identity = snapshot?.target.id {
                        controller.setBrightness(value, expectedDisplay: identity)
                    }
                }
            ))
            .help("Adjust only the selected display using native brightness control.")

            if let error = controller.errorMessage {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Brightness error: \(error)")
            }
            HStack {
                Button("Refresh display") { controller.retry() }
                Spacer()
                Button("Preview brightness") { controller.preview() }
            }
        }
        .onAppear { controller.beginUpdates() }
        .onDisappear { controller.endUpdates() }
    }
}
