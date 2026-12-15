import CoreLocation
import Foundation

/// One location fix for a widget refresh, read from `CLLocationUpdate.liveUpdates()`.
@MainActor
enum DeviceLocation {
    /// A fix this recent is reused without starting location updates.
    private static let freshAge: TimeInterval = 120
    /// When no new fix arrives in time, a last-known fix up to this old is used instead.
    private static let fallbackAge: TimeInterval = 15 * 60
    private static let deadline: Duration = .seconds(10)

    private enum Failure: LocalizedError {
        case permission, widgetPermission, unavailable, timeout

        var errorDescription: String? {
            switch self {
            case .permission: "Allow location in the app, then refresh."
            case .widgetPermission: "Allow widget location in Settings, then refresh."
            case .unavailable: "Location unavailable. Try refreshing again."
            case .timeout: "Location timed out. Try refreshing again."
            }
        }
    }

    static func current() async throws -> CLLocation {
        let manager = CLLocationManager()
        if let error = authorizationError(manager) { throw error }
        if let cached = manager.location, usable(cached, maxAge: freshAge) { return cached }

        let fix = try await withThrowingTaskGroup(of: CLLocation?.self) { group in
            group.addTask { try await firstFix() }
            group.addTask {
                try await Task.sleep(for: deadline)
                return nil
            }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
        }
        if let fix { return fix }
        if let last = manager.location, usable(last, maxAge: fallbackAge) { return last }
        throw Failure.timeout
    }

    private static func firstFix() async throws -> CLLocation? {
        for try await update in CLLocationUpdate.liveUpdates() {
            if update.authorizationDenied || update.authorizationDeniedGlobally || update.authorizationRestricted {
                throw Failure.permission
            }
            if let location = update.location, usable(location, maxAge: freshAge) { return location }
        }
        try Task.checkCancellation()
        throw Failure.unavailable
    }

    private static func authorizationError(_ manager: CLLocationManager) -> Failure? {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            if Bundle.main.bundleURL.pathExtension == "appex", !manager.isAuthorizedForWidgetUpdates {
                return .widgetPermission
            }
            return nil
        default:
            return .permission
        }
    }

    private static func usable(_ location: CLLocation, maxAge: TimeInterval) -> Bool {
        location.horizontalAccuracy >= 0
            && CLLocationCoordinate2DIsValid(location.coordinate)
            && abs(location.timestamp.timeIntervalSinceNow) <= maxAge
    }
}
