import Foundation
import ImageIO
@testable import OpenMedia
import Testing
import UniformTypeIdentifiers

private final class CoverProtocol: URLProtocol, @unchecked Sendable {
    override static func canInit(with _: URLRequest) -> Bool {
        true
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url, url.host == "i.scdn.co" else {
            Issue.record("Unexpected destination")
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let variant = url.lastPathComponent.last
        guard var image = Self.png(width: variant == "W" ? 8193 : 8),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "image/png"])
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        if variant == "L" {
            image.append(Data(count: 2 * 1024 * 1024))
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: image)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func png(width: Int) -> Data? {
        guard let context = CGContext(
            data: nil, width: width, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ), let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}

struct ArtworkDownloadTests {
    @Test func downloadChecksActualStreamAndImageDimensions() async throws {
        for variant in ["S", "W", "L"] {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [CoverProtocol.self]
            let url = try #require(URL(string: "https://i.scdn.co/image/0123456789abcdef01234567" + variant))
            let image = await SpotifyArtwork.download(url, using: config)
            #expect((image != nil) == (variant == "S"))
        }
    }

    @Test func redirectDelegateRefusesEvenAnotherSpotifyImage() async throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let url = try #require(URL(string: "https://i.scdn.co/image/0123456789abcdef01234567"))
        let redirect = try #require(HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: nil))
        let request = URLRequest(url: url)
        let accepted: URLRequest? = await withCheckedContinuation { result in
            NoArtworkRedirect().urlSession(session, task: session.dataTask(with: url), willPerformHTTPRedirection: redirect, newRequest: request) {
                result.resume(returning: $0)
            }
        }
        #expect(accepted == nil)
    }
}
