import CryptoKit
import Foundation

public enum WidgetFailure: LocalizedError {
    case incompatible, invalidDownload, missing, changed, unavailable, failed

    public var errorDescription: String? {
        switch self {
        case .incompatible: "Update the app to use this widget."
        case .invalidDownload: "Couldn’t verify this download. Refresh the catalog."
        case .missing: "Choose an installed widget in Edit Widget."
        case .changed: "Widget changed. Reopen it and try again."
        case .unavailable: "Open the app to finish setup."
        case .failed: "Couldn’t load the catalog. Try again."
        }
    }
}

public struct CatalogSnapshot: Sendable {
    public let page: CatalogPage?
    public let number: Int
    public let canGoBack: Bool
    public let error: String?
    public let statuses: [String: String]

    public func status(_ item: CatalogItem) -> String {
        statuses[item.programKey] ?? "Download"
    }
}

private final class FixedOrigin: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private struct CachedPage: Codable {
    let page: CatalogPage
    let etag: String?
    let date: Date
}

struct Transfer: Codable {
    let id: UUID
    let started: Date
    let item: CatalogItem
    var failed = false
    var active: Bool { !failed && Date().timeIntervalSince(started) < 120 }
}

private struct Browser: Codable {
    var history = [""]
    var pages: [String: CachedPage] = [:]
    var request: UUID?
    var error: String?
    var transfers: [String: Transfer] = [:]
    var cursor: String { history.last ?? "" }
    var page: CatalogPage? { pages[cursor]?.page }
}

public final class WidgetCatalog: Sendable {
    public enum Direction: String, Sendable { case previous, next, reload }
    private let store: WidgetStore
    private let endpoint: URL
    private let session: URLSession
    private let key: String
    private static let limit = 2
    static let maxBytes = 256 * 1024

    public init(store: WidgetStore, origin: URL, session: URLSession? = nil) throws {
        guard origin.scheme == "https", origin.host != nil else { throw WidgetFailure.invalidDownload }
        self.store = store
        self.endpoint = origin.appending(path: "v1/programs")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 8
        self.session = session ?? URLSession(configuration: configuration)
        self.key = "catalog-v1-" + origin.absoluteString
    }

    private func read() throws -> Browser {
        try store.record(key: key, as: Browser.self) ?? Browser()
    }

    private func change<T>(_ body: (inout Browser) throws -> T) throws -> T {
        try store.updateRecord(key: key, defaultValue: Browser(), body)
    }

    public func snapshot() throws -> CatalogSnapshot {
        let browser = try read()
        var statuses: [String: String] = [:]
        for item in browser.page?.items ?? [] {
            let installed = try store.installedDocument(programKey: item.id)
            if let installed, installed.program.revision >= item.revision {
                statuses[item.id] = "Downloaded"
            } else if let transfer = browser.transfers[item.id], transfer.item.revision == item.revision {
                statuses[item.id] = transfer.active ? "Downloading…" : "Retry"
            } else if installed != nil {
                statuses[item.id] = "Update"
            }
        }
        return CatalogSnapshot(page: browser.page, number: browser.history.count,
                               canGoBack: browser.history.count > 1, error: browser.error, statuses: statuses)
    }

    public func navigate(_ direction: Direction) async throws {
        let token = UUID()
        let history: [String] = try change { browser in
            browser.request = token
            browser.error = nil
            var path = browser.history
            switch direction {
            case .previous: if path.count > 1 { path.removeLast() }
            case .next: if let next = browser.page?.nextCursor { path.append(next) }
            case .reload: break
            }
            return path
        }
        let cursor = history.last ?? ""
        let cached = try read().pages[cursor]
        do {
            let entry: CachedPage
            if direction != .reload, let cached {
                entry = cached
            } else {
                var query = [URLQueryItem(name: "limit", value: String(Self.limit))]
                if !cursor.isEmpty { query.append(URLQueryItem(name: "cursor", value: cursor)) }
                var request = URLRequest(url: endpoint.appending(queryItems: query), timeoutInterval: 6)
                request.setValue(cached?.etag, forHTTPHeaderField: "If-None-Match")
                let (data, response) = try await fetch(request)
                if response.statusCode == 304, let cached {
                    entry = cached
                } else {
                    let page = try JSONDecoder().decode(CatalogPage.self, from: data)
                    guard page.items.count <= Self.limit, Set(page.items.map(\.id)).count == page.items.count,
                          page.items.allSatisfy(Self.valid), page.total >= page.items.count,
                          page.nextCursor.map({ !$0.isEmpty && !history.contains($0) && $0.utf8.count <= 256 }) ?? true
                    else { throw WidgetFailure.invalidDownload }
                    entry = CachedPage(page: page, etag: response.value(forHTTPHeaderField: "ETag"), date: Date())
                }
            }
            try change { browser in
                guard browser.request == token else { return }
                browser.pages[cursor] = entry
                browser.history = history
                if browser.pages.count > 32, let oldest = browser.pages.filter({ $0.key != cursor })
                    .min(by: { $0.value.date < $1.value.date }) {
                    browser.pages[oldest.key] = nil
                }
            }
        } catch {
            try change { browser in
                guard browser.request == token else { return }
                if cached != nil { browser.history = history }
                browser.error = "Offline · Retry"
            }
            throw error
        }
    }

    private static func valid(_ item: CatalogItem) -> Bool {
        !item.id.isEmpty && item.id.utf8.count <= 80 && item.id.utf8.allSatisfy {
            (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        } && item.revision > 0 && item.digest.count == 64 && item.digest.allSatisfy(\.isHexDigit)
    }

    private func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (bytes, response) = try await session.bytes(for: request, delegate: FixedOrigin())
        guard let http = response as? HTTPURLResponse, http.url == request.url,
              [200, 304].contains(http.statusCode), http.expectedContentLength <= Self.maxBytes else {
            throw WidgetFailure.failed
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < Self.maxBytes else { throw WidgetFailure.invalidDownload }
            data.append(byte)
        }
        return (data, http)
    }

    public func download(key programKey: String, revision: Int,
                         deferOnTimeout: ((URL, UUID) -> Void)? = nil) async throws {
        let transfer: Transfer? = try change { browser in
            guard let item = browser.pages.values.flatMap({ $0.page.items }).first(where: {
                $0.id == programKey && $0.revision == revision
            }) else { throw WidgetFailure.changed }
            if browser.transfers[programKey]?.active == true { return nil }
            let transfer = Transfer(id: UUID(), started: Date(), item: item)
            browser.transfers[programKey] = transfer
            browser.error = nil
            return transfer
        }
        guard let transfer else { return }
        let url = endpoint.appending(path: "\(programKey)/revisions/\(revision)")
        do {
            let (data, _) = try await fetch(URLRequest(url: url, timeoutInterval: 6))
            try finish(id: transfer.id, data: data)
        } catch let error as URLError where error.code == .timedOut && deferOnTimeout != nil {
            deferOnTimeout?(url, transfer.id)
        } catch {
            try fail(id: transfer.id, error: error)
            throw error
        }
    }

    func fail(id: UUID, error: Error) throws {
        try change { browser in
            guard let key = browser.transfers.first(where: { $0.value.id == id })?.key else { return }
            browser.transfers[key]?.failed = true
            browser.error = (error as? WidgetFailure)?.localizedDescription ?? "Download failed · Retry"
        }
    }

    func finish(id: UUID, data: Data) throws {
        guard let transfer = try read().transfers.values.first(where: { $0.id == id && $0.active }) else {
            throw WidgetFailure.changed
        }
        let item = transfer.item
        guard data.count <= Self.maxBytes,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == item.digest
        else { throw WidgetFailure.invalidDownload }
        let program = try JSONDecoder().decode(WidgetProgram.self, from: data)
        guard program.programKey == item.id, program.revision == item.revision,
              program.permissions == item.permissions, program.title == item.title, program.summary == item.summary,
              program.network == item.network, program.families == item.families, program.refresh == item.refresh,
              program.libraryVersion == item.libraryVersion,
              program.languageVersion == item.languageVersion else { throw WidgetFailure.invalidDownload }
        guard program.libraryVersion == 2, program.languageVersion == "1.3" else { throw WidgetFailure.incompatible }
        let runtime = try WidgetRuntime(program: program)
        try change { browser in
            guard browser.transfers[item.id]?.id == id else { throw WidgetFailure.changed }
            _ = try store.install(program: program, digest: item.digest, runtime: runtime)
            browser.transfers[item.id] = nil
        }
    }
}
