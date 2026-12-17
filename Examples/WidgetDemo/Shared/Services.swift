import DynamicWidgetKit
import Foundation
import WidgetKit

enum Demo {
    static let console = "WidgetConsole"
    static let display = "WidgetDisplay"
    static let origin = URL(string: "https://dynamicwidgetkit.winstondu.com")!

    /// The one switch for per-widget state. On: each placed Display widget keeps its own state and
    /// shows a Widget Instance picker. Off: every Display widget showing a program shares one state.
    static let perWidgetState = true

    static let setupDirections = """
        If you want to see downloaded widgets here, add an App Group capability to both the \
        WidgetDemo and WidgetExtension targets under Signing & Capabilities, then set the \
        DEMO_APP_GROUP build setting to that group. In the meantime, use the Console widget \
        to download dynamic widgets.
        """

    /// The App Group named by the `DEMO_APP_GROUP` build setting, when this process is entitled to it.
    static let group: String? = {
        guard let identifier = Bundle.main.object(forInfoDictionaryKey: "DemoAppGroup") as? String,
              !identifier.isEmpty,
              FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) != nil
        else { return nil }
        return identifier
    }()

    /// The shared App Group container, or this process's own Application Support folder without one.
    /// Without a group, the widget extension keeps its own library: Console downloads reach Display,
    /// but the app cannot see them.
    static func folder() throws -> URL {
        if let group, let shared = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) {
            return shared
        }
        let local = URL.applicationSupportDirectory
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        return local
    }

    static func store() throws -> WidgetStore {
        try WidgetStore(url: folder().appending(path: "Widgets-v2.sqlite"), account: "local", perWidgetState: perWidgetState)
    }

    static func host() throws -> WidgetHost {
        WidgetHost(store: try store(), kind: display, capabilities: ["location": { _ in
            let location = try await DeviceLocation.current()
            return ["latitude": .number(location.coordinate.latitude),
                    "longitude": .number(location.coordinate.longitude),
                    "accuracy": .number(location.horizontalAccuracy)]
        }])
    }

    static func browser() throws -> CatalogBrowser {
        try CatalogBrowser(host: host(), origin: origin)
    }

    static func reload() {
        for kind in [console, display] { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
    }

    static func download(key: String, revision: Int) async throws {
        defer { reload() }
        try await browser().download(key: key, revision: revision)
    }
}

extension CatalogItem {
    var permissionText: String {
        let requirements = permissions.map { $0.capitalized } + network
        return requirements.isEmpty ? "No permissions" : requirements.joined(separator: " · ")
    }
}
