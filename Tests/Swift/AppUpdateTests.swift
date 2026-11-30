import XCTest
@testable import Laundry

private final class ReleaseFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let mode = request.value(forHTTPHeaderField: "Fixture")
        let second = url.query?.contains("page=2") == true
        var headers = [String: String]()
        var json = "[]"
        if mode == "releases" {
            if second {
                json = #"[{"tag_name":"v1.10","draft":false,"prerelease":false}]"#
            } else {
                headers["Link"] = #"<next>; rel="next""#
                json = #"[{"tag_name":"ai-flash13","draft":false,"prerelease":false},{"tag_name":"v9.0","draft":true,"prerelease":false},{"tag_name":"v7.0","draft":false,"prerelease":true},{"tag_name":"v1.9","draft":false,"prerelease":false}]"#
            }
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: mode == "error" ? 403 : 200,
                                                              httpVersion: nil, headerFields: headers)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class AppUpdateTests: XCTestCase {
    private func session(_ mode: String) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ReleaseFixture.self]
        config.httpAdditionalHeaders = ["Fixture": mode]
        return URLSession(configuration: config)
    }

    func testNumericVersionsPaginationAndStableAppTags() async throws {
        let release = try await AppReleaseFeed.latest(for: "1.9.0", session: session("releases"))
        XCTAssertEqual(release, .available(tag: "v1.10"))
        XCTAssertEqual(release.releasePage?.absoluteString, "https://github.com/ababdotai/Laundry/releases/tag/v1.10")
        let equal = try await AppReleaseFeed.latest(for: "1.10.0", session: session("releases"))
        XCTAssertEqual(equal, .current)
    }

    @MainActor func testEmptyFeedAndFailureStayDistinct() async {
        let empty = AppUpdates(installed: "0.2.0", session: session("empty"))
        await empty.check()
        XCTAssertEqual(empty.status, .unpublished)
        let failed = AppUpdates(installed: "0.2.0", session: session("error"))
        await failed.check()
        XCTAssertEqual(failed.status, .failed)
    }
}
