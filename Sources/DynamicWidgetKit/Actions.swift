import AppIntents
import Foundation
import OpenUILang
import OpenUIExecute
import WidgetKit

public struct DynamicWidgetIntents: AppIntentsPackage {}

public struct WidgetCoordinate: Sendable {
    public let latitude: Double
    public let longitude: Double
    public let accuracy: Double

    public init(latitude: Double, longitude: Double, accuracy: Double) {
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
    }
}

public struct WidgetHost: Sendable {
    public let store: WidgetStore
    public let displayKind: String
    private let locationProvider: @Sendable () async throws -> WidgetCoordinate

    public init(store: WidgetStore, displayKind: String,
                location: @escaping @Sendable () async throws -> WidgetCoordinate = {
                    throw WidgetFailure.unavailable
                }) {
        self.store = store
        self.displayKind = displayKind
        self.locationProvider = location
    }

    @MainActor static var resolve: () throws -> WidgetHost = { throw WidgetFailure.unavailable }

    @MainActor public static func register(_ makeHost: @escaping () throws -> WidgetHost) {
        resolve = makeHost
    }

    @discardableResult
    public func execute(documentKey: String, revision: Int, actionKey: String,
                        family: String = "medium") async throws -> WidgetDocument {
        guard let document = try store.document(id: documentKey) else { throw WidgetFailure.missing }
        guard document.program.revision == revision else { throw WidgetFailure.changed }
        let runtime = try WidgetRuntime(program: document.program)
        let actionHost = ProgramExecuteHost(program: document.program, location: locationProvider)
        let result = try await runtime.apply(actionKey: actionKey, state: document.state, family: family) {
            function, args, state in
            let output = try await JavaScriptActions.run(
                script: document.program.actions,
                function: function,
                args: args.executeJSON,
                state: OpenUIExecute.JSON.object(state.mapValues(\.executeJSON)),
                host: actionHost
            )
            guard case .object(let state) = output else { throw RuntimeError.state }
            return try state.mapValues(JSON.init(executeJSON:))
        }
        return try store.mutate(id: documentKey, revision: revision) { current in
            guard current.program == document.program else { throw WidgetFailure.changed }
            if result.containsExecute, current.stateVersion != document.stateVersion {
                throw WidgetFailure.changed
            }
            return result.containsExecute
                ? result.state
                : try runtime.applyBuiltIn(actionKey: actionKey, state: current.state, family: family)
        }
    }

    @discardableResult
    public func refresh(documentKey: String, revision: Int, now: Date = .now) async throws -> WidgetDocument? {
        guard let document = try store.document(id: documentKey) else { throw WidgetFailure.missing }
        guard document.program.revision == revision else { throw WidgetFailure.changed }
        guard document.program.refresh != nil, now.timeIntervalSince(document.updatedAt) >= 300 else { return nil }
        let runtime = try WidgetRuntime(program: document.program)
        let actionHost = ProgramExecuteHost(program: document.program, location: locationProvider)
        let result = try await runtime.runRefresh(
            host: actionHost,
            state: document.state
        )
        return try store.mutate(id: documentKey, revision: revision) { current in
            guard current.program == document.program, current.stateVersion == document.stateVersion else {
                throw WidgetFailure.changed
            }
            return result
        }
    }

    @discardableResult
    public func save(_ state: WidgetState, for document: WidgetDocument) throws -> WidgetDocument {
        try store.mutate(id: document.id, revision: document.program.revision) { current in
            guard current.stateVersion == document.stateVersion else { throw WidgetFailure.changed }
            _ = try WidgetRuntime(program: current.program).render(state: state)
            return state
        }
    }
}

final class ProgramExecuteHost: ExecuteHost, @unchecked Sendable {
    private let program: WidgetProgram
    private let locationProvider: @Sendable () async throws -> WidgetCoordinate

    init(program: WidgetProgram, location: @escaping @Sendable () async throws -> WidgetCoordinate) {
        self.program = program
        self.locationProvider = location
    }

    func fetch(_ request: URLRequest) async throws -> ExecuteResponse {
        guard request.httpMethod?.uppercased() == "GET",
              request.httpBody == nil, request.httpBodyStream == nil,
              let url = request.url, url.scheme == "https", let host = url.host,
              url.user == nil, url.password == nil,
              url.port == nil || url.port == 443,
              program.network.contains(host.lowercased()) else {
            throw ExecuteError.host("This request is not permitted by the program.")
        }
        if let headerHost = request.value(forHTTPHeaderField: "Host"), headerHost.lowercased() != host.lowercased() {
            throw ExecuteError.host("This request is not permitted by the program.")
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 8
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var boundedRequest = request
        boundedRequest.timeoutInterval = 8
        let (bytes, response) = try await session.bytes(for: boundedRequest)
        guard let http = response as? HTTPURLResponse,
              http.url?.host?.lowercased() == host.lowercased() else {
            throw ExecuteError.host("The response is unavailable or too large.")
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 512 * 1024 else {
                throw ExecuteError.host("The response is unavailable or too large.")
            }
            data.append(byte)
        }
        var headers = [String: String]()
        for (header, value) in http.allHeaderFields {
            guard let key = header as? String else { continue }
            headers[key] = String(describing: value)
        }
        return ExecuteResponse(status: http.statusCode, headers: headers, body: data)
    }

    func location() async throws -> ExecuteCoordinate {
        guard program.permissions.contains("location") else {
            throw ExecuteError.host("This program does not have location permission.")
        }
        let coordinate = try await locationProvider()
        return ExecuteCoordinate(latitude: coordinate.latitude, longitude: coordinate.longitude,
                                 accuracy: coordinate.accuracy)
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public struct ExecuteWidgetAction: AppIntent {
    public static let title: LocalizedStringResource = "Run widget action"
    public static let isDiscoverable = false

    @Parameter(title: "Document") public var documentKey: String
    @Parameter(title: "Revision") public var revision: Int
    @Parameter(title: "Action") public var actionKey: String
    @Parameter(title: "Family") public var family: String

    public init() {}
    public init(documentKey: String, revision: Int, actionKey: String, family: String = "medium") {
        self.documentKey = documentKey
        self.revision = revision
        self.actionKey = actionKey
        self.family = family
    }

    public func perform() async throws -> some IntentResult {
        let host = try await WidgetHost.resolve()
        defer { WidgetCenter.shared.reloadTimelines(ofKind: host.displayKind) }
        try await host.execute(documentKey: documentKey, revision: revision, actionKey: actionKey,
                               family: family)
        return .result()
    }
}
