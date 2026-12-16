import DynamicWidgetKit
import Foundation

/// The catalog browsing state that the Console widget and the app library share: page history, cached
/// pages with their ETags, and downloads in progress. It lives in one `WidgetStore` record, so both
/// processes see the same page and the same download statuses.
struct CatalogBrowser: Sendable {
    enum Direction: String, Sendable { case previous, next, reload }

    enum Status: Sendable {
        case download, downloaded, downloading, retry, update

        var title: String {
            switch self {
            case .download: "Download"
            case .downloaded: "Downloaded"
            case .downloading: "Downloading…"
            case .retry: "Retry"
            case .update: "Update"
            }
        }

        /// Whether tapping starts a download.
        var canDownload: Bool { self != .downloaded && self != .downloading }
    }

    struct Snapshot: Sendable {
        let page: CatalogPage?
        let number: Int
        let canGoBack: Bool
        let error: String?
        let statuses: [String: Status]

        func status(_ item: CatalogItem) -> Status {
            statuses[item.programKey] ?? .download
        }
    }

    private struct CachedPage: Codable {
        let page: CatalogPage
        let etag: String?
        let date: Date
    }

    private struct Transfer: Codable {
        let id: UUID
        let started: Date
        let item: CatalogItem
        var failed = false
        var active: Bool { !failed && Date().timeIntervalSince(started) < 120 }
    }

    private struct Record: Codable {
        var history = [""]
        var pages: [String: CachedPage] = [:]
        /// The latest navigation; an older response that finishes later is dropped.
        var request: UUID?
        var error: String?
        var transfers: [String: Transfer] = [:]
        var cursor: String { history.last ?? "" }
        var page: CatalogPage? { pages[cursor]?.page }
    }

    private static let pageSize = 2
    private static let cachedPageLimit = 32

    private let host: WidgetHost
    private let catalog: WidgetCatalog
    private let key: String

    init(host: WidgetHost, origin: URL) throws {
        self.host = host
        self.catalog = try WidgetCatalog(origin: origin)
        // Cached pages hold `CatalogItem`s, whose fields follow the kit version. A record written by an
        // earlier build under another key is never read; the browser starts from the first page again.
        self.key = "catalog-kit\(WidgetProgram.kitVersion)-" + origin.absoluteString
    }

    func snapshot() throws -> Snapshot {
        let record = try read()
        var statuses: [String: Status] = [:]
        for item in record.page?.items ?? [] {
            // Every listed item is for this build's kit version. An installed revision for another kit
            // version, from an earlier build, does not run here, so an item with a newer revision updates it.
            let installed = try host.store.installedDocument(programKey: item.id)
            if let installed, installed.program.revision >= item.revision {
                statuses[item.id] = .downloaded
            } else if let transfer = record.transfers[item.id], transfer.item.revision == item.revision {
                statuses[item.id] = transfer.active ? .downloading : .retry
            } else if installed != nil {
                statuses[item.id] = .update
            }
        }
        return Snapshot(page: record.page, number: record.history.count, canGoBack: record.history.count > 1,
                        error: record.error, statuses: statuses)
    }

    func navigate(_ direction: Direction) async throws {
        let token = UUID()
        let history: [String] = try update { record in
            record.request = token
            record.error = nil
            var path = record.history
            switch direction {
            case .previous: if path.count > 1 { path.removeLast() }
            case .next: if let next = record.page?.nextCursor { path.append(next) }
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
            } else if let fetched = try await catalog.page(cursor: cursor.isEmpty ? nil : cursor, limit: Self.pageSize,
                                                           ifNoneMatch: cached?.etag) {
                // A next cursor already in the history would loop.
                guard fetched.page.nextCursor.map({ !history.contains($0) }) ?? true else {
                    throw WidgetError.download("invalid page")
                }
                entry = CachedPage(page: fetched.page, etag: fetched.etag, date: Date())
            } else if let cached {
                entry = cached
            } else {
                throw WidgetError.download("invalid page")
            }
            try update { record in
                guard record.request == token else { return }
                record.pages[cursor] = entry
                record.history = history
                if record.pages.count > Self.cachedPageLimit,
                   let oldest = record.pages.filter({ $0.key != cursor }).min(by: { $0.value.date < $1.value.date }) {
                    record.pages[oldest.key] = nil
                }
            }
        } catch {
            try update { record in
                guard record.request == token else { return }
                if cached != nil { record.history = history }
                record.error = "Offline · Retry"
            }
            throw error
        }
    }

    /// Downloads and installs the listed item with this key and revision, unless it is already downloading.
    func download(key programKey: String, revision: Int) async throws {
        let transfer: Transfer? = try update { record in
            guard let item = record.pages.values.flatMap(\.page.items).first(where: {
                $0.id == programKey && $0.revision == revision
            }) else { throw WidgetError.conflict }
            if record.transfers[programKey]?.active == true { return nil }
            let transfer = Transfer(id: UUID(), started: Date(), item: item)
            record.transfers[programKey] = transfer
            record.error = nil
            return transfer
        }
        guard let transfer else { return }
        do {
            let program = try await catalog.program(for: transfer.item)
            try await finish(transfer, program: program)
        } catch {
            try fail(transfer, error: error)
            throw error
        }
    }

    /// Installs before clearing the transfer, because the record update may not call the store.
    /// Installing the same bundle again is a no-op, so a lost race only repeats the install.
    private func finish(_ transfer: Transfer, program: WidgetProgram) async throws {
        guard let current = try read().transfers[transfer.item.id], current.id == transfer.id, current.active else {
            throw WidgetError.conflict
        }
        try await host.install(program, digest: transfer.item.digest)
        try update { record in
            if record.transfers[transfer.item.id]?.id == transfer.id { record.transfers[transfer.item.id] = nil }
        }
    }

    private func fail(_ transfer: Transfer, error: any Error) throws {
        try update { record in
            guard record.transfers[transfer.item.id]?.id == transfer.id else { return }
            record.transfers[transfer.item.id]?.failed = true
            record.error = switch error as? WidgetError {
            case .unsupportedProgram?, .invalidLayout?, .invalidState?, .script?:
                "Update the app to use this widget."
            case .download?:
                "Couldn’t verify this download. Refresh the catalog."
            default:
                "Download failed · Retry"
            }
        }
    }

    private func read() throws -> Record {
        try host.store.record(key, as: Record.self) ?? Record()
    }

    private func update<T>(_ body: (inout Record) throws -> T) throws -> T {
        try host.store.updateRecord(key, default: Record(), body)
    }
}
