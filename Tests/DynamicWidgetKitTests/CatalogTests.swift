import CryptoKit
import XCTest
@testable import DynamicWidgetKit

private final class CatalogProtocol: URLProtocol {
    static var response: ((URLRequest) throws -> Data)?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        do {
            let data = try Self.response!(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200,
                httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
}

final class CatalogTests: XCTestCase {
    private func fixture(_ key: String) throws -> Data {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try Data(contentsOf: repo.appending(path: "Programs/\(key).json"))
    }

    private func page(_ data: Data, next: String? = nil) throws -> Data {
        var item = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        item["digest"] = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        item.removeValue(forKey: "source")
        var page: [String: Any] = ["items": [item], "total": 2]
        page["nextCursor"] = next
        return try JSONSerialization.data(withJSONObject: page)
    }

    func testInstallRetryOfflinePagingAndDurableActions() async throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try WidgetStore(url: url, account: "local")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogProtocol.self]
        let catalog = try WidgetCatalog(store: store, origin: URL(string: "https://example.org")!,
                                        session: URLSession(configuration: config))
        let travel = try fixture("travel")
        let counter = try fixture("counter")
        let first = try page(travel, next: "second")
        let second = try page(counter)
        CatalogProtocol.response = { $0.url?.query?.contains("second") == true ? second : first }
        defer { CatalogProtocol.response = nil }
        try await catalog.navigate(.reload)
        try await catalog.navigate(.next)
        XCTAssertEqual(try catalog.snapshot().number, 2)
        for bad in [travel, Data(repeating: 1, count: 65537)] {
            CatalogProtocol.response = { _ in bad }
            do {
                try await catalog.download(key: "counter", revision: 1)
                XCTFail("Accepted invalid bundle")
            } catch {}
            XCTAssertEqual(try catalog.snapshot().statuses["counter"], "Retry")
            XCTAssertTrue(try store.documents().isEmpty)
        }

        CatalogProtocol.response = { _ in counter }
        try await catalog.download(key: "counter", revision: 1)
        try await catalog.download(key: "counter", revision: 1)
        XCTAssertEqual(try store.documents().count, 1)
        let original = try XCTUnwrap(store.installedDocument(programKey: "counter"))
        let copy = try store.duplicate(id: original.id)
        CatalogProtocol.response = { _ in throw URLError(.notConnectedToInternet) }
        try await catalog.navigate(.previous)
        XCTAssertEqual(try catalog.snapshot().number, 1)
        try await catalog.navigate(.next)
        XCTAssertEqual(try catalog.snapshot().statuses["counter"], "Downloaded")

        for expected in [42, 43] {
            let host = WidgetHost(store: try WidgetStore(url: url, account: "local"), displayKind: "Display")
            try await host.execute(documentKey: original.id, revision: 1, actionKey: "inc.action")
            XCTAssertEqual(try store.document(id: original.id)?.state["count"], .integer(expected))
        }
        XCTAssertEqual(try store.document(id: copy.id)?.state["count"], .integer(41))
        XCTAssertThrowsError(try WidgetHost(store: store, displayKind: "Display").save(original.state, for: original))
    }

    func testStationActionAndArrivals() async throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try WidgetStore(url: url, account: "local")
        let program = try JSONDecoder().decode(WidgetProgram.self, from: fixture("subway"))
        let runtime = try WidgetRuntime(program: program)
        let doc = try store.install(program: program, digest: "test", defaults: runtime.defaults)
        let board = SubwayBoard(name: "Times Sq", updated: 100, vacation: false, failed: false, trains: [
            .init(route: "1", direction: "South", at: 150), .init(route: "1", direction: "South", at: 130),
            .init(route: "1", direction: "North", at: 120), .init(route: "2", direction: "North", at: 90)
        ])
        XCTAssertEqual(board.groups(at: Date(timeIntervalSince1970: 100)).map { $0.map(\.at) }, [[120], [130, 150]])
        let json = String(decoding: try JSONEncoder().encode(board), as: UTF8.self)
        let host = WidgetHost(store: store, displayKind: "Display", station: { json })
        let updated = try await host.execute(documentKey: doc.id, revision: 1, actionKey: "locate.action")
        XCTAssertEqual(updated.state["station"], .string(json))
        XCTAssertNoThrow(try WidgetFace(document: updated))
    }
}
