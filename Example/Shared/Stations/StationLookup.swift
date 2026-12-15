import CoreLocation
import DynamicWidgetKit
import Foundation

enum StationLookup {
    private struct Index: Decodable {
        let stations: [Station]
    }

    private struct Station: Decodable {
        let id: String
        let name: String
        let lines: String
        let latitude: Double
        let longitude: Double
    }

    private enum Failure: LocalizedError {
        case missingStations, invalidBoard

        var errorDescription: String? {
            switch self {
            case .missingStations: "NYC station data unavailable."
            case .invalidBoard: "Train data unavailable. Try refreshing again."
            }
        }
    }

    private static let stations: [Station] = {
        guard let url = Bundle.main.url(forResource: "NYCSubwayStations", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let index = try? JSONDecoder().decode(Index.self, from: data) else { return [] }
        return index.stations
    }()

    @MainActor
    static func nearest() async throws -> String {
        let location = try await StationLocation().request()
        return try await nearest(to: location)
    }

    static func nearest(
        to location: CLLocation,
        fetch: (URL) async throws -> Data = Transiter.fetch
    ) async throws -> String {
        try Task.checkCancellation()
        let closest = stations.lazy.map { station in
            let center = CLLocation(latitude: station.latitude, longitude: station.longitude)
            return (station: station, distance: location.distance(from: center))
        }.min { $0.distance < $1.distance }
        guard let closest else { throw Failure.missingStations }
        guard closest.distance <= 40_234 else {
            return try encode(name: "", vacation: true)
        }

        // Only the public GTFS stop ID leaves the device.
        let station = closest.station
        let arrivals: Transiter
        do {
            let url = try Transiter.url(for: station.id)
            let data = try await fetch(url)
            arrivals = try JSONDecoder().decode(Transiter.self, from: data)
        } catch {
            try Task.checkCancellation()
            return try encode(name: "\(station.name) · \(station.lines)", failed: true)
        }
        try Task.checkCancellation()
        let name = arrivals.name.flatMap { $0.isEmpty || $0.utf8.count > 128 ? nil : $0 }
        return try encode(name: name ?? station.name, trains: arrivals.trains)
    }

    private static func encode(
        name: String, vacation: Bool = false, failed: Bool = false, trains: [SubwayBoard.Train] = []
    ) throws -> String {
        var upcoming = Array(trains.prefix(35))
        let updated = failed ? 0 : Int(Date().timeIntervalSince1970)
        let encoder = JSONEncoder()
        while true {
            let board = SubwayBoard(name: name, updated: updated, vacation: vacation, failed: failed, trains: upcoming)
            let data = try encoder.encode(board)
            if data.count <= 4096 { return String(decoding: data, as: UTF8.self) }
            // Long headsigns and JSON escaping can use more than one byte per character.
            guard upcoming.popLast() != nil else { throw Failure.invalidBoard }
        }
    }
}
