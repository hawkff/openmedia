import AppKit

struct PublicRelease: Decodable {
    let tagName: String
    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case draft, prerelease
    }

    let draft: Bool
    let prerelease: Bool

    static func version(_ text: String) -> [Int]? {
        let tag = text.first == "v" ? String(text.dropFirst()) : text
        let parts = tag.split(separator: ".", omittingEmptySubsequences: false)
        guard (1 ... 3).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else { return nil }
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == parts.count else { return nil }
        return numbers + Array(repeating: 0, count: 3 - numbers.count)
    }

    func newer(than installed: String) throws -> Bool {
        guard !draft, !prerelease, let remote = Self.version(tagName), let local = Self.version(installed) else {
            throw URLError(.cannotParseResponse)
        }
        return local.lexicographicallyPrecedes(remote)
    }
}

@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()
    @Published private(set) var checking = false

    func check() {
        guard !checking else { return }
        checking = true
        Task {
            let alert = NSAlert()
            let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            let session = URLSession(configuration: .ephemeral, delegate: NoArtworkRedirect(), delegateQueue: nil)
            defer { session.invalidateAndCancel(); checking = false }
            do {
                guard let url = URL(string: "https://api.github.com/repos/hawkff/openmedia/releases/latest") else { return }
                var request = URLRequest(url: url, timeoutInterval: 12)
                request.setValue("OpenMedia", forHTTPHeaderField: "User-Agent")
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                if http.statusCode == 404 {
                    alert.messageText = "No public release available"
                    alert.informativeText = "GitHub has no public release for OpenMedia yet."
                } else {
                    guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
                    var data = Data()
                    for try await byte in bytes {
                        guard data.count < 1024 * 1024 else { throw URLError(.dataLengthExceedsMaximum) }
                        data.append(byte)
                    }
                    let release = try JSONDecoder().decode(PublicRelease.self, from: data)
                    if try release.newer(than: installed) {
                        alert.messageText = "OpenMedia \(release.tagName) is available"
                        alert.informativeText = "You have \(installed). Download the new version from GitHub Releases."
                        alert.addButton(withTitle: "Open Release")
                        alert.addButton(withTitle: "Later")
                    } else {
                        alert.messageText = "OpenMedia is up to date"
                        alert.informativeText = "Installed version: \(installed)"
                    }
                }
            } catch {
                alert.messageText = "Couldn’t check for updates"
                alert.informativeText = "GitHub Releases is unavailable. Try again later."
            }
            NSApp.activate(ignoringOtherApps: true)
            let open = alert.runModal() == .alertFirstButtonReturn && alert.buttons.count == 2
            if open, let url = URL(string: "https://github.com/hawkff/openmedia/releases/latest") {
                NSWorkspace.shared.open(url)
            }
        }
    }
}
