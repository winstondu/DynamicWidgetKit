import DynamicWidgetCore
import DynamicWidgetScript
import Foundation

/// The `fetch` that programs see: a JavaScript prelude over one capability that enforces the manifest.
enum ProgramNetwork {
    /// The capability the prelude wraps and then removes from the global scope.
    static let capabilityName = "__fetch"
    /// The largest response body that `fetch` returns, in bytes.
    static let maximumResponseBytes = 512 * 1024
    private static let timeout: TimeInterval = 8

    static let prelude = """
        (() => {
          const call = globalThis.__fetch;
          delete globalThis.__fetch;
          globalThis.fetch = (url, options) => call({
            url: String(url),
            method: options?.method ?? "GET",
            headers: options?.headers ?? {},
            body: options?.body ?? null
          }).then((response) => ({
            status: response.status,
            ok: response.status >= 200 && response.status < 300,
            headers: response.headers,
            text: () => Promise.resolve(response.body),
            json: () => Promise.resolve(response.body).then(JSON.parse)
          }));
        })();
        """

    /// Takes `{url, method, headers, body}` and returns `{status, headers, body}`. Only HTTPS GET requests
    /// without a body or credentials, on the default port, to one of `hosts`, are sent.
    static func capability(allowing hosts: [String]) -> ScriptCapability {
        { input in try await fetch(input, allowing: hosts) }
    }

    private static func fetch(_ input: JSONValue, allowing hosts: [String]) async throws -> JSONValue {
        let urlRequest = try permittedRequest(for: input, allowing: hosts)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        let (bytes, response) = try await session.bytes(for: urlRequest, delegate: RefuseRedirects())
        guard let http = response as? HTTPURLResponse,
              let host = http.url?.host()?.lowercased(), host == urlRequest.url?.host()?.lowercased() else {
            throw WidgetError.denied("response unavailable")
        }
        var body = Data()
        for try await byte in bytes {
            guard body.count < maximumResponseBytes else { throw WidgetError.denied("response too large") }
            body.append(byte)
        }
        var headers: [String: JSONValue] = [:]
        for (key, value) in http.allHeaderFields {
            guard let name = key as? String else { continue }
            headers[name] = .string(String(describing: value))
        }
        return ["status": .number(Double(http.statusCode)), "headers": .object(headers),
                "body": .string(String(decoding: body, as: UTF8.self))]
    }

    private static func permittedRequest(for input: JSONValue, allowing hosts: [String]) throws -> URLRequest {
        let denied = WidgetError.denied("request not permitted")
        guard let text = input["url"]?.stringValue, let url = URL(string: text), url.scheme == "https",
              let host = url.host()?.lowercased(), hosts.contains(host),
              url.user() == nil, url.password() == nil, url.port == nil || url.port == 443,
              input["method"]?.stringValue?.uppercased() == "GET",
              (input["body"] ?? .null) == .null,
              let fields = (input["headers"] ?? .object([:])).objectValue else { throw denied }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "GET"
        for (name, field) in fields {
            guard let value = field.stringValue,
                  name.lowercased() != "host" || value.lowercased() == host else { throw denied }
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }
}

/// Refuses every redirect, so a response always comes from the requested URL.
final class RefuseRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
