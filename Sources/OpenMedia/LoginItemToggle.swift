import ServiceManagement
import SwiftUI

struct LoginItemToggle: View {
    @State private var status = SMAppService.mainApp.status
    @State private var error: String?
    @Environment(\.controlActiveState) private var active

    var body: some View {
        Toggle("Open at login", isOn: Binding(get: { status == .enabled || status == .requiresApproval }, set: { update($0) }))
            .onChange(of: active) { _ in status = SMAppService.mainApp.status }
        if status == .requiresApproval {
            Button("Allow in Login Items settings") { SMAppService.openSystemSettingsLoginItems() }
        }
        if let error {
            Text(error).font(.callout).foregroundStyle(.secondary)
        }
    }

    private func update(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            error = nil
        } catch {
            self.error = "Could not change the login item: \(error.localizedDescription)"
        }
        status = SMAppService.mainApp.status
    }
}
