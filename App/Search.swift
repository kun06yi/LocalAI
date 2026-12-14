import Foundation
import Security

enum KeyStore {
    private static let base: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "LocalAI") + ".search",
        kSecAttrAccount as String: "brave"
    ]
    static func read() throws -> String {
        var q = base
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let data = result as? Data, let key = String(data: data, encoding: .utf8) else { throw Failure("Keychain read failed.") }
        return key
    }
    static func save(_ value: String) throws {
        if value.isEmpty {
            let status = SecItemDelete(base as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure("Keychain update failed.") }
            return
        }
        let attrs: [String: Any] = [kSecValueData as String: Data(value.utf8), kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(base as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            guard SecItemAdd(base.merging(attrs) { _, new in new } as CFDictionary, nil) == errSecSuccess else { throw Failure("Keychain update failed.") }
        } else if status != errSecSuccess { throw Failure("Keychain update failed.") }
    }
}

final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum Search {
    static func clean(_ html: String) -> String {
        html.replacingOccurrences(of: #"(?is)<(script|style|nav|header|footer)\b[^>]*>.*?</\1>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]{0,2048}>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.urlCredentialStorage = nil
        c.urlCache = nil
        return URLSession(configuration: c, delegate: NoRedirect(), delegateQueue: nil)
    }()
    static func fetch(_ request: URLRequest, limit: Int, html: Bool = false, via transport: URLSession = session) async throws -> Data {
        let (bytes, response) = try await transport.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse else { throw Failure("Invalid HTTP response.") }
        guard (200..<300).contains(http.statusCode) else { throw Failure("HTTP \(http.statusCode)") }
        if html && http.mimeType != "text/html" { throw Failure("Page is not HTML.") }
        if !html && response.expectedContentLength > limit { throw Failure("Response too large.") }
        var data = Data()
        for try await byte in bytes {
            if data.count == limit {
                if html { break }
                throw Failure("Response too large.")
            }
            data.append(byte)
        }
        try Task.checkCancellation()
        return data
    }
    static func recent(_ text: String) -> Bool {
        ["today","current","latest","search","look up","price","weather","news","source","今天","最新","现在","搜索","查一下","价格","天气","新闻","来源","今年"].contains { text.localizedCaseInsensitiveContains($0) }
    }
    static func query(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let subject = trimmed.replacingOccurrences(
            of: #"(?i)^(?:(?:please\s+)?(?:search for|look up|find information (?:on|about))\s+|(?:请帮我|帮我|请)?(?:搜索一下|查一下|搜索|查询)[：:，,\s]*)"#,
            with: "", options: .regularExpression
        )
        let words = (subject.isEmpty ? trimmed : subject).split(whereSeparator: \.isWhitespace)
        return String(words.prefix(24).joined(separator: " ").prefix(180))
    }
    static func safeURL(_ s: String) -> URL? {
        guard let url = URL(string: s), url.scheme == "https", let host = url.host, host.contains("."), url.user == nil, url.password == nil else { return nil }
        return url
    }
    // Only these publisher-owned HTTPS origins can receive automatic page reads.
    static func publisher(_ u: URL) -> Bool {
        guard let host = u.host?.lowercased(), u.port == nil || u.port == 443 else { return false }
        return ["www.who.int","www.nasa.gov","www.apple.com","developer.apple.com","en.wikipedia.org","zh.wikipedia.org","www.un.org","www.worldbank.org"].contains(host)
    }
    static func retrieve(_ query: String, provider: any SearchProvider) async throws -> [Source] {
        var seen = Set<String>()
        let results = try await provider.search(query).filter { source in
            var parts = URLComponents(url: source.url, resolvingAgainstBaseURL: false)
            parts?.fragment = nil
            return seen.insert(parts?.string ?? source.url.absoluteString).inserted
        }
        var list = Array((results.filter { publisher($0.url) } + results.filter { !publisher($0.url) }).prefix(3))
        for i in list.indices.prefix(2) where publisher(list[i].url) {
            do {
                let data = try await fetch(URLRequest(url: list[i].url, timeoutInterval: 5), limit: 160_000, html: true)
                let html = String(decoding: data, as: UTF8.self)
                let body = html.range(of: #"<body\b[^>]*>"#, options: [.regularExpression,.caseInsensitive]).map { String(html[$0.upperBound...]) } ?? ""
                let text = clean(body)
                if text.count >= 100 { list[i].excerpt = String(text.prefix(1000)); list[i].bodyRead = true }
            } catch { try Task.checkCancellation() }
        }
        guard !list.isEmpty else { throw Failure("No usable search results.") }
        return list
    }
}

protocol SearchProvider: Sendable { func search(_ query: String) async throws -> [Source] }
private struct Hit: Decodable {
    var title: String?
    var url: String?
    var content: String?
    var description: String?
    var publishedDate: String?
    var page_age: String?
    var source: Source? {
        guard let title, let url, let link = Search.safeURL(url) else { return nil }
        return Source(title: String(Search.clean(title).prefix(200)), url: link, excerpt: String(Search.clean(content ?? description ?? "").prefix(650)), date: publishedDate ?? page_age)
    }
}
struct SearXNG: SearchProvider {
    var endpoint: String
    var transport = Search.session
    func search(_ query: String) async throws -> [Source] {
        guard var c = URLComponents(string: endpoint), c.scheme == "https", c.host != nil, c.user == nil, c.password == nil else { throw Failure("Configure an HTTPS SearXNG search endpoint.") }
        if c.path.isEmpty || c.path == "/" { c.path = "/search" }
        c.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "format", value: "json")]
        guard let url = c.url else { throw Failure("Invalid endpoint.") }
        struct Response: Decodable { var results: [Hit] }
        let data = try await Search.fetch(URLRequest(url: url, timeoutInterval: 12), limit: 600_000, via: transport)
        return try JSONDecoder().decode(Response.self, from: data).results.compactMap(\.source)
    }
}
struct Brave: SearchProvider {
    var credential: @Sendable () throws -> String = { try KeyStore.read() }
    var transport = Search.session
    func search(_ query: String) async throws -> [Source] {
        let key = try credential()
        guard !key.isEmpty else { throw Failure("Save a Brave Search API key first.") }
        var c = URLComponents()
        c.scheme = "https"; c.host = "api.search.brave.com"; c.path = "/res/v1/web/search"
        c.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "count", value: "5")]
        guard let url = c.url else { throw Failure("Invalid endpoint.") }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue(key, forHTTPHeaderField: "X-Subscription-Token")
        struct Response: Decodable { struct Web: Decodable { var results: [Hit] }; var web: Web? }
        let data = try await Search.fetch(req, limit: 600_000, via: transport)
        return try JSONDecoder().decode(Response.self, from: data).web?.results.compactMap(\.source) ?? []
    }
}

/// Public search results in RSS form. No account or service configuration is required.
struct PublicWebSearch: SearchProvider {
    var transport = Search.session

    func search(_ query: String) async throws -> [Source] {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "cn.bing.com"
        components.path = "/search"
        components.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "format", value: "rss")]
        guard let url = components.url else { throw Failure("Invalid endpoint.") }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("application/rss+xml, application/xml;q=0.9, text/xml;q=0.8", forHTTPHeaderField: "Accept")
        let data = try await Search.fetch(request, limit: 96_000, via: transport)
        return try Self.parse(data)
    }

    static func parse(_ data: Data) throws -> [Source] {
        guard let text = String(data: data, encoding: .utf8),
              text.range(of: "<!DOCTYPE", options: .caseInsensitive) == nil,
              text.range(of: "<!ENTITY", options: .caseInsensitive) == nil else {
            throw Failure("Public search returned an invalid feed.")
        }
        let reader = SearchFeedReader()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse(), reader.isRSS else { throw Failure("Public search returned an invalid feed.") }
        guard !reader.results.isEmpty else { throw Failure("No usable search results.") }
        return reader.results
    }
}

private final class SearchFeedReader: NSObject, XMLParserDelegate {
    private var path: [String] = []
    private var fields: [String: String] = [:]
    private(set) var results: [Source] = []
    private(set) var isRSS = false
    private let recognized = ["title", "link", "description", "pubDate"]

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        path.append(name)
        if path == ["rss"] { isRSS = true }
        if path == ["rss", "channel", "item"] { fields.removeAll(keepingCapacity: true) }
        if path.count > 24 { parser.abortParsing() }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { append(string) }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        if let value = String(data: data, encoding: .utf8) { append(value) }
    }

    private func append(_ text: String) {
        guard path.count == 4, path.prefix(3).elementsEqual(["rss", "channel", "item"]),
              let name = path.last, recognized.contains(name) else { return }
        fields[name] = String(((fields[name] ?? "") + text).prefix(4096))
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if path == ["rss", "channel", "item"], results.count < 20,
           let link = fields["link"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           let url = Search.safeURL(link), let title = fields["title"], !title.isEmpty {
            results.append(Source(title: String(Search.clean(title).prefix(200)), url: url,
                                  excerpt: String(Search.clean(fields["description"] ?? "").prefix(650)),
                                  date: fields["pubDate"].map { String($0.prefix(100)) }))
        }
        if !path.isEmpty { path.removeLast() }
    }
}
