import Foundation
import ImageIO
import UniformTypeIdentifiers

enum SpotifyArtwork {
    static func allowed(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host == "i.scdn.co", parts.port == nil,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else { return false }
        let path = parts.percentEncodedPath
        guard path.hasPrefix("/image/") else { return false }
        let id = path.dropFirst(7)
        return (20 ... 100).contains(id.count) && id.utf8.allSatisfy {
            (48 ... 57).contains($0) || (65 ... 90).contains($0) || (97 ... 122).contains($0)
        }
    }

    static func download(_ url: URL, using config: URLSessionConfiguration = .ephemeral) async -> Data? {
        guard allowed(url), !Task.isCancelled else { return nil }
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 10
        let session = URLSession(configuration: config, delegate: NoArtworkRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let limit = 2 * 1024 * 1024
        do {
            let (bytes, response) = try await session.bytes(from: url)
            guard response.url == url, (response as? HTTPURLResponse)?.statusCode == 200,
                  ["image/jpeg", "image/png", "image/webp"].contains(response.mimeType),
                  response.expectedContentLength <= limit else { return nil }
            var data = Data()
            for try await byte in bytes {
                guard !Task.isCancelled, data.count < limit else { return nil }
                data.append(byte)
            }
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source),
                  [UTType.jpeg.identifier, UTType.png.identifier, UTType.webP.identifier].contains(type as String) else { return nil }
            return thumbnail(data)
        } catch { return nil }
    }

    static func thumbnail(_ data: Data) -> Data? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 144]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int, (1 ... 8192).contains(width),
              let height = props[kCGImagePropertyPixelHeight] as? Int, (1 ... 8192).contains(height), width * height <= 25_000_000,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? bytes as Data : nil
    }
}

final class NoArtworkRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
