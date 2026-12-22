import SwiftUI

/// The macOS permission for handling media keys. Apple has renamed its page and changed how to grant it.
struct KeyAccess {
    static let current = KeyAccess(ProcessInfo.processInfo.operatingSystemVersion)

    let page: String
    /// From macOS 27.3, an app can only ask to be listed. The person has to add it.
    let addedByHand: Bool

    init(_ version: OperatingSystemVersion) {
        let release = (version.majorVersion, version.minorVersion)
        addedByHand = release >= (27, 3)
        page = addedByHand ? "System & App Protection Override" : release >= (27, 0) ? "Device Control and Data Access" : "Accessibility"
    }

    /// macOS keeps this address for the page under all three names.
    static let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
}

struct KeyAccessGuide: View {
    var access = KeyAccess.current
    /// The permission worked before, so an old entry is probably in the way.
    var renewing = false
    let request: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        if access.addedByHand {
            let next = renewing ? 3 : 2
            Text(introduction).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                step(1, "Click **Open System Settings** below.")
                if renewing { step(2, "Select **OpenMedia** in the list and click **−**. If it isn't there, go to the next step.") }
                step(next, "Click **+** under the list, then **OpenMedia**. If you don't see it, click **Choose App…** and find it.")
                step(next + 1, "Click **Override System Protections**, not **Choose Apps**. These keys don't belong to one app.")
                step(next + 2, "Click **OK** next to each item, then **Allow System & App Protection Override**. Enter your password.")
            }
            Button("Open System Settings…") {
                // Asking first puts OpenMedia under Recently Requested in the + menu.
                request()
                if let url = KeyAccess.settings { openURL(url) }
            }
            .buttonStyle(.borderedProminent)
            Text(
                "The warning is long because macOS uses one permission for many kinds of control. "
                    + "OpenMedia asks only for media key events. It doesn't read your typing or files."
            ).settingsNote()
            if !renewing { Text("If OpenMedia is already in the list, select it and click − before you add it.").settingsNote() }
            Text("If nothing changes here, quit and reopen OpenMedia.").settingsNote()
            Text("To skip this, choose macOS for both sets of keys above. Your own shortcuts and Now Playing work without it.")
                .settingsNote()
        } else {
            Text("OpenMedia needs access under \(access.page) to handle these keys. Until you allow it, macOS handles them.").settingsNote()
            HStack {
                Button("Request access…", action: request).buttonStyle(.borderedProminent)
                KeyAccessLink(access: access)
            }
        }
    }

    private var introduction: String {
        renewing
            ? "OpenMedia had this permission before. After an update, macOS needs you to remove it and add it again."
            : "macOS handles these keys until you add OpenMedia to \(access.page). OpenMedia can't add itself."
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(number).").monospacedDigit().foregroundStyle(.secondary)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

struct KeyAccessLink: View {
    var access = KeyAccess.current

    var body: some View {
        if let url = KeyAccess.settings { Link("Open \(access.page)", destination: url) }
    }
}
