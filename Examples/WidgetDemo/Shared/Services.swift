import DynamicWidgetKit
import Foundation
import WidgetKit

enum Demo {
    static let group = "group.com.winstondu.DynamicWidgetKit"
    static let console = "WidgetConsole"
    static let display = "WidgetDisplay"
    static let sessionID = (Bundle.main.bundleIdentifier ?? "WidgetDemo") + ".downloads"
    static let origin = URL(string: "https://dynamicwidgetkit.winstondu.com")!

    static func store() throws -> WidgetStore {
        guard let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { throw WidgetFailure.unavailable }
        return try WidgetStore(url: folder.appending(path: "Widgets-v2.sqlite"), account: "local")
    }

    static func host() throws -> WidgetHost {
        WidgetHost(store: try store(), displayKind: display, location: {
            let location = try await DeviceLocation().request()
            return WidgetCoordinate(latitude: location.coordinate.latitude,
                                    longitude: location.coordinate.longitude,
                                    accuracy: location.horizontalAccuracy)
        })
    }

    static func catalog() throws -> WidgetCatalog {
        try WidgetCatalog(store: store(), origin: origin)
    }

    static let transfers: WidgetTransfers? = {
        guard let catalog = try? catalog() else { return nil }
        return WidgetTransfers(identifier: sessionID, group: group, catalog: catalog) { reload() }
    }()

    static func reload() {
        for kind in [console, display] { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
    }

    static func download(key: String, revision: Int) async throws {
        defer { reload() }
        let catalog = try catalog()
        try await catalog.download(key: key, revision: revision, deferOnTimeout: transfers?.enqueue)
    }
}

extension CatalogItem {
    var permissionText: String {
        let requirements = permissions.map { $0.capitalized } + network
        return requirements.isEmpty ? "No permissions" : requirements.joined(separator: " · ")
    }
}
