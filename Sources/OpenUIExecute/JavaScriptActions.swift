import Foundation
@preconcurrency import JavaScriptCore
import CoreFoundation

public indirect enum JSON: Equatable, Codable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSON].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSON].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    fileprivate var foundationValue: Any {
        switch self {
        case .null: NSNull()
        case .bool(let value): value
        case .number(let value): value
        case .string(let value): value
        case .array(let values): values.map(\.foundationValue)
        case .object(let values): values.mapValues(\.foundationValue)
        }
    }

    fileprivate init(foundationValue: Any) throws {
        switch foundationValue {
        case is NSNull: self = .null
        case let value as NSNumber:
            if CFGetTypeID(value) == CFBooleanGetTypeID() {
                self = .bool(value.boolValue)
            } else {
                self = .number(value.doubleValue)
            }
        case let value as String: self = .string(value)
        case let value as [Any]: self = .array(try value.map(JSON.init(foundationValue:)))
        case let value as [String: Any]:
            self = .object(try value.mapValues(JSON.init(foundationValue:)))
        default: throw ExecuteError.invalidResult
        }
    }

    public func encoded() throws -> Data {
        try JSONSerialization.data(withJSONObject: foundationValue, options: [.fragmentsAllowed, .sortedKeys])
    }
}

public enum ExecuteError: LocalizedError, Equatable {
    case invalidFunction
    case script(String)
    case timeout
    case host(String)
    case invalidResult
    case resultTooLarge

    public var errorDescription: String? {
        switch self {
        case .invalidFunction: "The action function is unavailable."
        case .script(let message): message
        case .timeout: "The action took too long."
        case .host(let message): message
        case .invalidResult: "The action returned invalid state."
        case .resultTooLarge: "The action result is too large."
        }
    }
}

final class WeakJavaScriptContext: @unchecked Sendable {
    private weak var context: JSContext?

    init(_ context: JSContext) {
        self.context = context
    }

    var isReleased: Bool { context == nil }
    var contextIfAlive: JSContext? { context }
}

public struct ExecuteResponse: Sendable {
    public let status: Int
    public let headers: [String: String]
    public let body: Data

    public init(status: Int, headers: [String: String], body: Data) {
        self.status = status
        self.headers = headers
        self.body = body
    }
}

public struct ExecuteCoordinate: Sendable {
    public let latitude: Double
    public let longitude: Double
    public let accuracy: Double

    public init(latitude: Double, longitude: Double, accuracy: Double) {
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
    }
}

public protocol ExecuteHost: Sendable {
    func fetch(_ request: URLRequest) async throws -> ExecuteResponse
    func location() async throws -> ExecuteCoordinate
}

public enum JavaScriptActions {
    public static let libraryFragment = """
    {
      "actions": {
        "Execute": {
          "signature": "Execute(function: string, args?: any)",
          "description": "Run a function from the program's actions.js"
        }
      },
      "schema": {
        "actions": {
          "Execute": {
            "params": {
              "type": "object",
              "properties": {
                "function": { "type": "string" },
                "args": {}
              },
              "required": ["function"]
            }
          }
        }
      }
    }
    """

    public static func functionNames(script: String) throws -> Set<String> {
        let queue = DispatchQueue(label: "com.dynamicwidgetkit.execute.validation.\(UUID().uuidString)")
        let semaphore = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var result: Result<Set<String>, Error>?
        queue.async {
            let validation: Result<Set<String>, Error>
            if let context = JSContext() {
                context.evaluateScript("globalThis.eval = undefined; globalThis.Function = undefined;")
                if let exception = context.exception {
                    validation = .failure(ExecuteError.script(exception.toString() ?? "Invalid actions.js."))
                } else if let global = context.globalObject,
                          let getNames = context.evaluateScript("Object.getOwnPropertyNames"),
                          let isFunction = context.evaluateScript("(value) => typeof value === 'function'"),
                          let originalNames = getNames.call(withArguments: [global])?.toArray() as? [String] {
                    context.evaluateScript(script)
                    if let exception = context.exception {
                        validation = .failure(ExecuteError.script(exception.toString() ?? "Invalid actions.js."))
                    } else if let currentNames = getNames.call(withArguments: [global])?.toArray() as? [String] {
                        let original = Set(originalNames)
                        let functions = currentNames.filter { name in
                            guard !original.contains(name),
                                  let value = global.objectForKeyedSubscript(name) else { return false }
                            return isFunction.call(withArguments: [value])?.toBool() == true
                        }
                        validation = .success(Set(functions))
                    } else {
                        validation = .failure(ExecuteError.invalidResult)
                    }
                } else {
                    validation = .failure(ExecuteError.invalidResult)
                }
            } else {
                validation = .failure(ExecuteError.invalidResult)
            }
            lock.withLock { result = validation }
            semaphore.signal()
        }
        guard semaphore.wait(timeout: .now() + .seconds(2)) == .success else { throw ExecuteError.timeout }
        return try lock.withLock { try result!.get() }
    }

    public static func run(
        script: String,
        function: String,
        args: JSON = .object([:]),
        state: JSON,
        host: any ExecuteHost,
        timeout: Duration = .seconds(10)
    ) async throws -> JSON {
        try await run(
            script: script, function: function, args: args, state: state,
            host: host, timeout: timeout, contextObserver: nil
        )
    }

    static func run(
        script: String,
        function: String,
        args: JSON,
        state: JSON,
        host: any ExecuteHost,
        timeout: Duration,
        contextObserver: (@Sendable (WeakJavaScriptContext) -> Void)?
    ) async throws -> JSON {
        guard case .object = state else { throw ExecuteError.invalidResult }
        let queue = DispatchQueue(label: "com.dynamicwidgetkit.execute.\(UUID().uuidString)")
        return try await withCheckedThrowingContinuation { continuation in
            let lock = NSLock()
            var finished = false
            var timeoutTask: Task<Void, Never>?
            func finish(_ result: Result<JSON, Error>) {
                let (shouldResume, task) = lock.withLock { () -> (Bool, Task<Void, Never>?) in
                    guard !finished else { return (false, nil) }
                    finished = true
                    defer { timeoutTask = nil }
                    return (true, timeoutTask)
                }
                guard shouldResume else { return }
                task?.cancel()
                continuation.resume(with: result)
            }

            let task = Task {
                do {
                    try await Task.sleep(for: timeout)
                } catch {
                    return
                }
                finish(.failure(ExecuteError.timeout))
            }
            let cancelTask = lock.withLock {
                if finished { return true }
                timeoutTask = task
                return false
            }
            if cancelTask { task.cancel() }

            queue.async {
                guard let context = JSContext(), let stateObject = state.foundationValue as? [String: Any] else {
                    finish(.failure(ExecuteError.invalidResult))
                    return
                }
                let weakContext = WeakJavaScriptContext(context)
                contextObserver?(weakContext)
                context.exceptionHandler = { _, exception in
                    finish(.failure(ExecuteError.script(exception?.toString() ?? "JavaScript action failed.")))
                }
                context.evaluateScript("""
                    globalThis.eval = undefined;
                    globalThis.Function = undefined;
                    globalThis.setTimeout = undefined;
                    globalThis.setInterval = undefined;
                    globalThis.console = { log: function() {} };
                    globalThis.__widgetMakeFetchResponse = function(result) {
                      return {
                        status: result.status,
                        ok: result.ok,
                        headers: result.headers,
                        text: function() { return Promise.resolve(result.body); },
                        json: function() { return Promise.resolve(JSON.parse(result.body)); }
                      };
                    };
                    """)
                let fetch: @convention(block) (String, JSValue?) -> JSValue? = { urlString, options in
                    guard let promiseContext = weakContext.contextIfAlive else { return nil }
                    return JSValue(newPromiseIn: promiseContext) { resolve, reject in
                        queue.async {
                            Task {
                                do {
                                    guard let url = URL(string: urlString) else {
                                        throw ExecuteError.host("Invalid request URL.")
                                    }
                                    let requestOptions: JSValue?
                                    if let options, !options.isUndefined, !options.isNull {
                                        guard options.isObject else {
                                            throw ExecuteError.host("Fetch options must be an object.")
                                        }
                                        requestOptions = options
                                    } else {
                                        requestOptions = nil
                                    }
                                    let method = requestOptions?.objectForKeyedSubscript("method")?.toString() ?? "GET"
                                    var request = URLRequest(url: url)
                                    request.httpMethod = method
                                    if let headers = requestOptions?.objectForKeyedSubscript("headers"),
                                       let values = headers.toDictionary() as? [String: String] {
                                        values.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
                                    }
                                    let response = try await host.fetch(request)
                                    queue.async {
                                        guard let context = weakContext.contextIfAlive else { return }
                                        let body = String(decoding: response.body, as: UTF8.self)
                                        let result: [String: Any] = [
                                            "status": response.status,
                                            "ok": (200..<300).contains(response.status),
                                            "headers": response.headers,
                                            "body": body
                                        ]
                                        let payload = JSValue(object: result, in: context)!
                                        let responseObject = context.objectForKeyedSubscript("__widgetMakeFetchResponse")!
                                            .call(withArguments: [payload])!
                                        resolve?.call(withArguments: [responseObject])
                                    }
                                } catch {
                                    queue.async {
                                        guard let context = weakContext.contextIfAlive else { return }
                                        reject?.call(withArguments: [
                                            JSValue(object: error.localizedDescription, in: context)!
                                        ])
                                    }
                                }
                            }
                        }
                    }
                }
                let location: @convention(block) () -> JSValue? = {
                    guard let promiseContext = weakContext.contextIfAlive else { return nil }
                    return JSValue(newPromiseIn: promiseContext) { resolve, reject in
                        Task {
                            do {
                                let coordinate = try await host.location()
                                queue.async {
                                    guard let context = weakContext.contextIfAlive else { return }
                                    resolve?.call(withArguments: [JSValue(object: [
                                        "latitude": coordinate.latitude,
                                        "longitude": coordinate.longitude,
                                        "accuracy": coordinate.accuracy
                                    ], in: context)!])
                                }
                            } catch {
                                queue.async {
                                    guard let context = weakContext.contextIfAlive else { return }
                                    reject?.call(withArguments: [
                                        JSValue(object: error.localizedDescription, in: context)!
                                    ])
                                }
                            }
                        }
                    }
                }
                context.setObject(fetch, forKeyedSubscript: "fetch" as NSString)
                context.setObject(location, forKeyedSubscript: "location" as NSString)
                context.evaluateScript(script)
                if let exception = context.exception {
                    finish(.failure(ExecuteError.script(exception.toString() ?? "Invalid actions.js.")))
                    return
                }
                let name = String(reflecting: function)
                guard let action = context.objectForKeyedSubscript(function),
                      context.evaluateScript("typeof globalThis[\(name)]")?.toString() == "function" else {
                    finish(.failure(ExecuteError.invalidFunction))
                    return
                }
                let ctx = JSValue(object: [
                    "state": stateObject,
                    "args": args.foundationValue,
                    "now": Date().timeIntervalSince1970 * 1_000
                ], in: context)!
                let returned = action.call(withArguments: [ctx])
                if let exception = context.exception {
                    finish(.failure(ExecuteError.script(exception.toString() ?? "JavaScript action failed.")))
                    return
                }
                let resolve: @convention(block) (JSValue?) -> Void = { value in
                    queue.async {
                        do {
                            let resultValue = value?.isObject == true ? value! : ctx.objectForKeyedSubscript("state")!
                            guard let object = resultValue.toObject() else { throw ExecuteError.invalidResult }
                            let result = try JSON(foundationValue: object)
                            guard case .object = result else { throw ExecuteError.invalidResult }
                            guard try result.encoded().count <= 64 * 1024 else { throw ExecuteError.resultTooLarge }
                            finish(.success(result))
                        } catch {
                            finish(.failure(error))
                        }
                    }
                }
                let reject: @convention(block) (JSValue?) -> Void = { value in
                    finish(.failure(ExecuteError.script(value?.toString() ?? "JavaScript action failed.")))
                }
                if returned?.isObject == true, returned?.hasProperty("then") == true {
                    returned?.invokeMethod("then", withArguments: [resolve, reject])
                } else {
                    resolve(returned)
                }
            }
        }
    }
}

import CoreFoundation
