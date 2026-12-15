import Foundation

/// Each process owns a separate background session, reattached when iOS delivers events.
public final class WidgetTransfers: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    public let identifier: String
    private let group: String
    private let catalog: WidgetCatalog
    private let reload: @Sendable () -> Void
    private let lock = NSLock()
    private var connection: URLSession?
    private var completion: (() -> Void)?
    private var eventsFinished = false

    public init(identifier: String, group: String, catalog: WidgetCatalog,
                reload: @escaping @Sendable () -> Void) {
        self.identifier = identifier
        self.group = group
        self.catalog = catalog
        self.reload = reload
    }

    private func session() -> URLSession {
        lock.withLock {
            if let connection { return connection }
            let config = URLSessionConfiguration.background(withIdentifier: identifier)
            config.sharedContainerIdentifier = group
            config.timeoutIntervalForResource = 90
            let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
            connection = session
            return session
        }
    }

    public func enqueue(url: URL, id: UUID) {
        let task = session().downloadTask(with: url)
        task.taskDescription = id.uuidString
        task.resume()
    }

    public func resumeEvents(completion: @escaping () -> Void) {
        lock.withLock { self.completion = completion }
        _ = session()
        completeIfReady()
    }

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                           didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                           totalBytesExpectedToWrite: Int64) {
        if max(totalBytesWritten, totalBytesExpectedToWrite) > WidgetCatalog.maxBytes {
            downloadTask.cancel()
        }
    }

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                           didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription.flatMap(UUID.init(uuidString:)) else { return }
        do {
            guard let response = downloadTask.response as? HTTPURLResponse, response.statusCode == 200,
                  response.url == downloadTask.originalRequest?.url,
                  try location.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max <= WidgetCatalog.maxBytes
            else { throw WidgetFailure.invalidDownload }
            try catalog.finish(id: id, data: Data(contentsOf: location))
        } catch {
            try? catalog.fail(id: id, error: error)
        }
        reload()
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let id = task.taskDescription.flatMap(UUID.init(uuidString:)) else { return }
        try? catalog.fail(id: id, error: error)
        reload()
    }

    public func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        lock.withLock { eventsFinished = true }
        completeIfReady()
    }

    private func completeIfReady() {
        let callback: (() -> Void)? = lock.withLock {
            guard eventsFinished, let completion else { return nil }
            eventsFinished = false
            self.completion = nil
            return completion
        }
        if let callback { DispatchQueue.main.async { callback() } }
    }
}
