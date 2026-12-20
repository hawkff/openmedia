import Foundation
@testable import OpenMedia
import Testing

struct UpdateTests {
    @Test func comparesStableVersionsNumerically() throws {
        let release = try JSONDecoder().decode(PublicRelease.self, from: Data(#"{"tag_name":"v1.10.0","draft":false,"prerelease":false}"#.utf8))
        #expect(try release.newer(than: "1.9.9"))
        #expect(try !release.newer(than: "1.10"))
        #expect(try !release.newer(than: "2.0.0"))
        for bad in ["", "v", "1.2-beta", "-2", "1..2", "1.0.0.0", "1/2", "1.2.3\n"] {
            #expect(PublicRelease.version(bad) == nil)
        }
    }
}
