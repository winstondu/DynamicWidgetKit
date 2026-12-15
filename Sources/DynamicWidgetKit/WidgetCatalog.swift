import CryptoKit
import DynamicWidgetCore
import Foundation

/// One program's manifest as the catalog lists it, with the SHA-256 of its bundle.
public struct CatalogItem: Codable, Hashable, Sendable, Identifiable {
    public let programKey: String
    public let revision: Int
    public let title: String
    public let summary: String
    public let permissions: [String]
    public let network: [String]
    public let families: [String]
    public let refresh: String?
    /// The kit version the revision is written for: always `WidgetProgram.kitVersion` in a validated page.
    public let kitVersion: Int
    /// Lowercase hexadecimal SHA-256 of the bundle.
    public let digest: String
    public var id: String { programKey }
}

public struct CatalogPage: Codable, Hashable, Sendable {
    public let items: [CatalogItem]
    public let nextCursor: String?
    public let previousCursor: String?
    public let total: Int
}

/// A client for a catalog server: `GET v1/programs?kit=<n>` pages and `GET v1/programs/<key>/revisions/<n>` bundles.
///
/// Pages ask for `WidgetProgram.kitVersion`, so they list each program's newest revision for this build.
public struct WidgetCatalog: Sendable {
    private let endpoint: URL
    private let session: URLSession

    public init(origin: URL, session: URLSession? = nil) throws {
        guard origin.scheme == "https", origin.host() != nil else { throw WidgetError.download("origin not HTTPS") }
        endpoint = origin.appending(path: "v1/programs")
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForResource = 8
            configuration.urlCache = nil
            self.session = URLSession(configuration: configuration)
        }
    }

    /// One validated page of the newest revisions for this build's kit version, or nil when the server
    /// answers 304 to `etag`.
    public func page(cursor: String? = nil, limit: Int,
                     ifNoneMatch etag: String? = nil) async throws -> (page: CatalogPage, etag: String?)? {
        var query = [URLQueryItem(name: "kit", value: String(WidgetProgram.kitVersion)),
                     URLQueryItem(name: "limit", value: String(limit))]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        var request = URLRequest(url: endpoint.appending(queryItems: query),
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        let (data, response) = try await fetch(request)
        if response.statusCode == 304 { return nil }
        guard let page = try? JSONDecoder().decode(CatalogPage.self, from: data),
              page.items.count <= limit, page.total >= page.items.count,
              Set(page.items.map(\.id)).count == page.items.count, page.items.allSatisfy(Self.isValid),
              [page.nextCursor, page.previousCursor].allSatisfy({ $0.map(Self.isValidCursor) ?? true }) else {
            throw WidgetError.download("invalid page")
        }
        return (page, response.value(forHTTPHeaderField: "ETag"))
    }

    /// Downloads and verifies the item's bundle.
    public func program(for item: CatalogItem) async throws -> WidgetProgram {
        let (data, response) = try await fetch(URLRequest(url: bundleURL(for: item), timeoutInterval: 6))
        guard response.statusCode == 200 else { throw WidgetError.download("bundle unavailable") }
        return try Self.verify(data, for: item)
    }

    public func bundleURL(for item: CatalogItem) -> URL {
        endpoint.appending(path: "\(item.programKey)/revisions/\(item.revision)")
    }

    /// The program in `data`, if it is the bundle that `item` describes.
    public static func verify(_ data: Data, for item: CatalogItem) throws -> WidgetProgram {
        guard data.count <= WidgetProgram.Limit.bundle else { throw WidgetError.download("bundle too large") }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == item.digest.lowercased() else { throw WidgetError.download("digest mismatch") }
        guard let program = try? JSONDecoder().decode(WidgetProgram.self, from: data) else {
            throw WidgetError.download("invalid bundle")
        }
        guard program.programKey == item.programKey, program.revision == item.revision,
              program.title == item.title, program.summary == item.summary,
              program.permissions == item.permissions, program.network == item.network,
              program.families.map(\.rawValue) == item.families, program.refresh == item.refresh,
              program.kitVersion == item.kitVersion else {
            throw WidgetError.download("manifest mismatch")
        }
        return program
    }

    /// A 200 or 304 response from exactly `request.url`, with a body of at most the bundle limit.
    private func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let limit = WidgetProgram.Limit.bundle
        let (bytes, response) = try await session.bytes(for: request, delegate: RefuseRedirects())
        guard let http = response as? HTTPURLResponse, http.url == request.url,
              [200, 304].contains(http.statusCode), http.expectedContentLength <= limit else {
            throw WidgetError.download("response unavailable")
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw WidgetError.download("response too large") }
            data.append(byte)
        }
        return (data, http)
    }

    private static func isValid(_ item: CatalogItem) -> Bool {
        !item.programKey.isEmpty && item.programKey.utf8.count <= 80
            && item.programKey.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }
            && item.revision > 0 && item.kitVersion == WidgetProgram.kitVersion
            && item.digest.utf8.count == 64 && item.digest.allSatisfy(\.isHexDigit)
    }

    private static func isValidCursor(_ cursor: String) -> Bool {
        !cursor.isEmpty && cursor.utf8.count <= 256
    }
}
