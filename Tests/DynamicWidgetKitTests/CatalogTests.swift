import CryptoKit
import Foundation
import XCTest
@testable import DynamicWidgetKit

private final class CatalogProtocol: URLProtocol {
    static var responder: ((URLRequest) throws -> Data)?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            let data = try Self.responder!(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(
                url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil
            )!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
}

final class CatalogTests: XCTestCase {
    func testV2BundleInstallsFromCatalogAndVerifiesDigest() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try WidgetStore(url: url, account: "local")
        let program = testProgram(
            "$count = 41\nadd = Button(\"Add\", @Set($count, $count + 1))\nroot = Widget([Metric(\"Count\", $count), add])",
            state: ["count": .number(41)]
        ).withKey("counter")
        let bundle = try JSONEncoder().encode(program)
        let digest = SHA256.hash(data: bundle).map { String(format: "%02x", $0) }.joined()
        var metadata = try XCTUnwrap(JSONSerialization.jsonObject(with: bundle) as? [String: Any])
        metadata.removeValue(forKey: "files")
        metadata["digest"] = digest
        let page = try JSONSerialization.data(withJSONObject: [
            "items": [metadata], "nextCursor": NSNull(), "previousCursor": NSNull(), "total": 1
        ])
        CatalogProtocol.responder = { request in
            request.url?.path == "/v1/programs" ? page : bundle
        }
        defer { CatalogProtocol.responder = nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CatalogProtocol.self]
        let catalog = try WidgetCatalog(
            store: store, origin: URL(string: "https://example.org")!,
            session: URLSession(configuration: configuration)
        )
        try await catalog.navigate(.reload)
        try await catalog.download(key: "counter", revision: 1)
        let installed = try XCTUnwrap(store.documents().first)
        XCTAssertEqual(installed.program, program)
        let snapshot = try catalog.snapshot()
        XCTAssertEqual(snapshot.status(try XCTUnwrap(snapshot.page?.items.first)), "Downloaded")
    }
}

private extension WidgetProgram {
    func withKey(_ key: String) -> WidgetProgram {
        WidgetProgram(
            programKey: key, revision: revision, title: title, summary: summary,
            permissions: permissions, network: network, families: families, refresh: refresh,
            libraryVersion: libraryVersion, languageVersion: languageVersion,
            layout: layout, actions: actions, initialState: initialState
        )
    }
}
