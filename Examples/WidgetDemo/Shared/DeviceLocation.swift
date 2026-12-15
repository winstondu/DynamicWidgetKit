import CoreLocation
import Foundation

// Create the manager on the main run loop so delegate callbacks, cancellation
// and the deadline all complete the request on the same actor.
@MainActor
final class DeviceLocation: NSObject, @preconcurrency CLLocationManagerDelegate {
    private let manager: CLLocationManager
    private var continuation: CheckedContinuation<CLLocation, Error>?
    private var deadline: Task<Void, Never>?

    override init() {
        manager = CLLocationManager()
        super.init()
    }

    @MainActor
    static func current() async throws -> CLLocation {
        try await DeviceLocation().request()
    }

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

    private var authorizationError: Failure? {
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

    func request() async throws -> CLLocation {
        MainActor.assertIsolated()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            if let authorizationError { throw authorizationError }
            return try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                manager.delegate = self
                manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
                deadline = Task {
                    do {
                        try await Task.sleep(for: .seconds(5))
                        finish(.failure(Failure.timeout))
                    } catch {
                        // The request completed before the deadline.
                    }
                }
                manager.requestLocation()
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if let authorizationError { finish(.failure(authorizationError)) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(.failure(authorizationError ?? Failure.unavailable))
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last, location.horizontalAccuracy >= 0,
              CLLocationCoordinate2DIsValid(location.coordinate),
              abs(location.timestamp.timeIntervalSinceNow) <= 60 else {
            finish(.failure(Failure.unavailable))
            return
        }
        finish(.success(location))
    }

    private func finish(_ result: Result<CLLocation, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        deadline?.cancel()
        deadline = nil
        manager.delegate = nil
        manager.stopUpdatingLocation()
        continuation.resume(with: result)
    }
}
