import CryptoKit
import Foundation
import Synchronization
import Testing
import DynamicWidgetKit

private typealias Reply = (status: Int, headers: [String: String], body: Data)

/// Responders by host, so tests running in parallel each serve their own origin.
private let responders = Mutex<[String: @Sendable (URLRequest) -> Reply]>([:])

private final class StubProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let host = request.url?.host() ?? ""
        guard let url = request.url, let respond = responders.withLock({ $0[host] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let reply = respond(request)
        let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                       headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// A catalog at a fresh origin whose server answers with `respond`.
private func stubCatalog(_ respond: @escaping @Sendable (URLRequest) -> Reply) throws -> WidgetCatalog {
    let host = UUID().uuidString.lowercased() + ".example"
    responders.withLock { $0[host] = respond }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubProtocol.self]
    return try WidgetCatalog(origin: URL(string: "https://\(host)")!, session: URLSession(configuration: configuration))
}

private let counter = WidgetProgram(
    programKey: "counter", revision: 1, title: "Counter",
    files: .init(layout: "$count = 0\nadd = Button(\"Add\", @Set($count, $count + 1))\nroot = Widget([Text(\"\" + $count), add])",
                 state: ["count": 41]))

/// The bundle bytes and the page item JSON object that lists them.
private func listing(_ program: WidgetProgram) throws -> (bundle: Data, item: [String: Any]) {
    let bundle = try JSONEncoder().encode(program)
    var item = try #require(JSONSerialization.jsonObject(with: bundle) as? [String: Any])
    item.removeValue(forKey: "files")
    item["digest"] = SHA256.hash(data: bundle).map { String(format: "%02x", $0) }.joined()
    return (bundle, item)
}

private func pageData(_ items: [[String: Any]], total: Int? = nil) throws -> Data {
    try JSONSerialization.data(withJSONObject: [
        "items": items, "nextCursor": NSNull(), "previousCursor": NSNull(), "total": total ?? items.count
    ] as [String: Any])
}

private func catalogItem(_ json: [String: Any]) throws -> CatalogItem {
    try JSONDecoder().decode(CatalogItem.self, from: JSONSerialization.data(withJSONObject: json))
}

struct CatalogTests {
    @Test func originMustBeHTTPS() {
        #expect(throws: WidgetError.self) { try WidgetCatalog(origin: URL(string: "http://example.org")!) }
    }

    @Test func pageDecodesAndHonoursETag() async throws {
        let (_, item) = try listing(counter)
        let page = try pageData([item])
        let catalog = try stubCatalog { request in
            guard let url = request.url, url.path() == "/v1/programs" else { return (404, [:], Data()) }
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            guard query.filter({ $0.name == "kit" }).map(\.value) == ["5"],
                  query.contains(URLQueryItem(name: "limit", value: "2")) else { return (400, [:], Data()) }
            if request.value(forHTTPHeaderField: "If-None-Match") == "\"v1\"" { return (304, [:], Data()) }
            return (200, ["ETag": "\"v1\""], page)
        }
        let first = try #require(try await catalog.page(limit: 2))
        #expect(first.etag == "\"v1\"")
        #expect(first.page.items.map(\.id) == ["counter"])
        #expect(first.page.items.first?.kitVersion == 5)
        #expect(first.page.total == 1)
        #expect(try await catalog.page(limit: 2, ifNoneMatch: "\"v1\"") == nil)
    }

    @Test func invalidPagesAreRejected() async throws {
        let (_, item) = try listing(counter)
        var badDigest = item
        badDigest["digest"] = "xyz"
        var badKey = item
        badKey["programKey"] = "Not Valid"
        var otherKit = item
        otherKit["kitVersion"] = WidgetProgram.kitVersion + 1
        var noKit = item
        noKit.removeValue(forKey: "kitVersion")
        let pages = [
            try pageData([item, item]),
            try pageData([badDigest]),
            try pageData([badKey]),
            try pageData([otherKit]),
            try pageData([noKit]),
            try pageData([item], total: 0),
            Data("not json".utf8)
        ]
        for page in pages {
            let catalog = try stubCatalog { _ in (200, [:], page) }
            await #expect(throws: WidgetError.download("invalid page")) { try await catalog.page(limit: 2) }
        }
        let one = try pageData([item])
        let catalog = try stubCatalog { _ in (200, [:], one) }
        await #expect(throws: WidgetError.download("invalid page")) { try await catalog.page(limit: 0) }
    }

    @Test func verifyChecksDigestAndManifest() throws {
        let (bundle, json) = try listing(counter)
        let item = try catalogItem(json)
        #expect(try WidgetCatalog.verify(bundle, for: item) == counter)
        #expect(throws: WidgetError.download("digest mismatch")) {
            try WidgetCatalog.verify(bundle + Data(" ".utf8), for: item)
        }
        let fields: [(String, Any)] = [("title", "Other"), ("families", ["small"]), ("permissions", ["location"]),
                                       ("kitVersion", WidgetProgram.kitVersion + 1)]
        for (field, value) in fields {
            var changed = json
            changed[field] = value
            let item = try catalogItem(changed)
            #expect(throws: WidgetError.download("manifest mismatch")) { try WidgetCatalog.verify(bundle, for: item) }
        }
    }

    @Test func downloadedProgramInstalls() async throws {
        let (bundle, json) = try listing(counter)
        let page = try pageData([json])
        let catalog = try stubCatalog { request in
            switch request.url?.path() ?? "" {
            case "/v1/programs": (200, [:], page)
            case "/v1/programs/counter/revisions/1": (200, [:], bundle)
            default: (404, [:], Data())
            }
        }
        let item = try #require(try await catalog.page(limit: 2)?.page.items.first)
        let program = try await catalog.program(for: item)
        #expect(program == counter)

        let store = try WidgetStore(url: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".sqlite"),
                                    account: "test")
        let document = try await WidgetHost(store: store, kind: "test").install(program, digest: item.digest)
        #expect(document.program == counter)
        #expect(document.state["count"] == 41)
    }
}
