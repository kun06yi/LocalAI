import XCTest

/// An in-process transport fixture. All URLs end here, including the Brave endpoint.
private final class FixtureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url,
              let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "q" })?.value else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return
        }
        let isBrave = url.host == "api.search.brave.com"
        let status = query == "limited" ? 429 : 200
        let hit = #"{"title":"Fixture result","content":"summary","description":"summary","url":"https://example.org/source","publishedDate":"2025-01-01"}"#
        let data: Data
        if query == "limited" { data = Data() }
        else if query == "invalid" { data = Data("broken json".utf8) }
        else {
            XCTAssertEqual(query, "公开 data")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Subscription-Token"), isBrave ? "test-value" : nil)
            XCTAssertEqual(url.path, isBrave ? "/res/v1/web/search" : "/search")
            data = Data((isBrave ? "{\"web\":{\"results\":[\(hit)]}}" : "{\"results\":[\(hit)]}").utf8)
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type":"application/json"]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class SearchAdapterTests: XCTestCase {
    func testPublicSearchFeed() throws {
        let xml = """
        <rss version="2.0"><channel><title>Search</title>
        <item><title>中文 &amp; English</title><link>https://example.org/resource</link>
        <description><![CDATA[<b>Sample</b> result]]></description>
        <pubDate>Sat, 05 Dec 2026 00:00:00 GMT</pubDate></item>
        <item><title>Unsafe</title><link>file:///tmp/local</link></item></channel></rss>
        """
        let results = try PublicWebSearch.parse(Data(xml.utf8))
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.title, "中文 & English")
        XCTAssertEqual(results.first?.excerpt, "Sample result")
        XCTAssertThrowsError(try PublicWebSearch.parse(Data("<html>Blocked</html>".utf8)))
        XCTAssertThrowsError(try PublicWebSearch.parse(Data("<!DOCTYPE rss><rss/>".utf8)))
    }

    func testProviderRequestsAndParsing() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let searx = SearXNG(endpoint: "https://search.example.org", transport: session)
        let brave = Brave(credential: { "test-value" }, transport: session)
        for provider: any SearchProvider in [searx as any SearchProvider, brave as any SearchProvider] {
            let rows = try await provider.search("公开 data")
            XCTAssertEqual(rows.first?.url.absoluteString, "https://example.org/source")
            XCTAssertEqual(rows.first?.excerpt, "summary")
        }
        do { _ = try await searx.search("limited"); XCTFail("Expected HTTP 429") }
        catch { XCTAssertTrue(error.localizedDescription.contains("429")) }
        do { _ = try await searx.search("invalid"); XCTFail("Expected decoding error") }
        catch { XCTAssertTrue(error is DecodingError) }
        let recovered = try await searx.search("公开 data")
        XCTAssertEqual(recovered.first?.date, "2025-01-01")
    }
}
