import CoreLocation
import DynamicWidgetKit
import XCTest
@testable import WidgetDemo

final class StationTests: XCTestCase {
    private let grandCentral = CLLocation(latitude: 40.7518, longitude: -73.97685)

    private final class LocationManager: CLLocationManager {
        var status = CLAuthorizationStatus.notDetermined
        var onRequest: (() -> Void)?
        var stopped = false

        override var authorizationStatus: CLAuthorizationStatus { status }
        override func requestLocation() { onRequest?() }
        override func stopUpdatingLocation() { stopped = true }
    }

    @MainActor
    func testLocationRequiresExistingPermission() async {
        let manager = LocationManager()
        manager.onRequest = { XCTFail("Requested location without permission") }
        for status in [CLAuthorizationStatus.notDetermined, .denied, .restricted] {
            manager.status = status
            do {
                _ = try await StationLocation(manager: manager).request()
                XCTFail("Expected permission error")
            } catch {
                XCTAssertNotNil(error as? LocalizedError)
            }
        }
    }

    @MainActor
    func testCancellationStopsPendingLocation() async {
        let manager = LocationManager()
        manager.status = .authorizedWhenInUse
        let started = expectation(description: "Requested one fix")
        manager.onRequest = { started.fulfill() }
        let request = Task { try await StationLocation(manager: manager).request() }
        await fulfillment(of: [started], timeout: 1)
        request.cancel()
        do {
            _ = try await request.value
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
            XCTAssertTrue(manager.stopped)
            XCTAssertNil(manager.delegate)
        }
    }

    private func decode(_ json: String) throws -> SubwayBoard {
        XCTAssertLessThanOrEqual(json.utf8.count, 4096)
        return try JSONDecoder().decode(SubwayBoard.self, from: Data(json.utf8))
    }

    func testLookupSendsOnlyStationIDAndReturnsOrderedArrivals() async throws {
        let json = try await StationLookup.nearest(to: grandCentral) { url in
            XCTAssertEqual(url.absoluteString,
                "https://realtimerail.nyc/transiter/v0.6/systems/us-ny-subway/stops/631?skip_service_maps=true&skip_alerts=true&skip_transfers=true")
            return Data("""
                {"name":"Grand Central","stopTimes":[
                    {"arrival":{"time":"1900000030"},"trip":{"route":{"id":"GS"},"directionId":true}},
                    {"departure":{"time":1900000020},"trip":{"route":{"id":"4"},"destination":{"name":"Woodlawn"}}},
                    {"arrival":{"time":"1900000010"},"departure":{"time":"1900000015"},
                     "headsign":"Downtown & Brooklyn","trip":{"route":{"id":"6X"}}},
                    {"arrival":{"time":"bad"}},{"arrival":{"time":"0"}}
                ]}
                """.utf8)
        }
        let board = try decode(json)
        XCTAssertFalse(board.failed)
        XCTAssertFalse(board.vacation)
        XCTAssertEqual(board.name, "Grand Central")
        XCTAssertEqual(board.trains.map(\.at), [1900000010, 1900000020, 1900000030])
        XCTAssertEqual(board.trains.map(\.route), ["6", "4", "S"])
        XCTAssertEqual(board.trains.map(\.direction), ["Downtown", "Woodlawn", "Uptown"])
        XCTAssertEqual(Double(board.updated), Date().timeIntervalSince1970, accuracy: 5)
    }

    func testOfflineFallbackUsesBundledStationAndRoutes() async throws {
        let astoria = CLLocation(latitude: 40.775, longitude: -73.912)
        let json = try await StationLookup.nearest(to: astoria) { url in
            XCTAssertEqual(url.lastPathComponent, "R01")
            throw URLError(.notConnectedToInternet)
        }
        let board = try decode(json)
        XCTAssertTrue(board.failed)
        XCTAssertFalse(board.vacation)
        XCTAssertEqual(board.name, "Astoria-Ditmars Blvd · N W")
        XCTAssertTrue(board.trains.isEmpty)
    }

    func testMalformedFeedAndEmptyServiceAreDistinct() async throws {
        let ferry = CLLocation(latitude: 40.643748, longitude: -74.073643)
        let malformed = try await StationLookup.nearest(to: ferry) { url in
            XCTAssertEqual(url.lastPathComponent, "S31")
            return Data("{}".utf8)
        }
        let failure = try decode(malformed)
        XCTAssertTrue(failure.failed)
        XCTAssertEqual(failure.name, "St George · SI")

        let empty = try await StationLookup.nearest(to: ferry) { _ in Data(#"{"stopTimes":[]}"#.utf8) }
        let success = try decode(empty)
        XCTAssertFalse(success.failed)
        XCTAssertTrue(success.trains.isEmpty)
        XCTAssertEqual(success.name, "St George")
    }

    func testOnlyFetchesWithinTwentyFiveMiles() async throws {
        // Points about 40 and 41 km north of Wakefield-241 St.
        let nearby = CLLocation(latitude: 41.263125, longitude: -73.85062)
        let inside = try await StationLookup.nearest(to: nearby) { url in
            XCTAssertEqual(url.lastPathComponent, "201")
            return Data(#"{"stopTimes":[]}"#.utf8)
        }
        XCTAssertFalse(try decode(inside).vacation)

        let far = CLLocation(latitude: 41.273125, longitude: -73.85062)
        let outside = try await StationLookup.nearest(to: far) { _ in
            XCTFail("Vacation mode should be determined locally")
            return Data()
        }
        let board = try decode(outside)
        XCTAssertTrue(board.vacation)
        XCTAssertFalse(board.failed)
        XCTAssertTrue(board.name.isEmpty)
        XCTAssertTrue(board.trains.isEmpty)
    }

    func testKeepsEarliestTrainsWithinCountAndEncodedByteLimits() async throws {
        for direction in ["Downtown", String(repeating: "界", count: 64)] {
            let rows = (1...50).reversed().map { offset in
                ["arrival": ["time": String(1900000000 + offset)], "headsign": direction] as [String: Any]
            }
            let data = try JSONSerialization.data(withJSONObject: ["stopTimes": rows])
            let json = try await StationLookup.nearest(to: grandCentral) { _ in data }
            let board = try decode(json)
            XCTAssertEqual(board.trains.first?.at, 1900000001)
            if direction == "Downtown" {
                XCTAssertEqual(board.trains.count, 35)
                XCTAssertEqual(board.trains.last?.at, 1900000035)
            } else {
                XCTAssertLessThan(board.trains.count, 35)
            }
        }
    }
}
