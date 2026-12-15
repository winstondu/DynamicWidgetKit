import DynamicWidgetKit
import Foundation

// Transiter v0.6, NYC Subway (MTA realtime data via realtimerail.nyc).
struct Transiter: Decodable {
    let name: String?
    private let stopTimes: [StopTime]

    private struct StopTime: Decodable {
        let arrival: Event?
        let departure: Event?
        let headsign: String?
        let trip: Trip?
    }

    private struct Event: Decodable {
        let time: Int?

        // Protobuf JSON serializes 64-bit timestamps as decimal strings.
        private enum CodingKeys: CodingKey { case time }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            if let text = try? fields.decode(String.self, forKey: .time) {
                time = Int(text)
            } else {
                time = try? fields.decode(Int.self, forKey: .time)
            }
        }
    }

    private struct Trip: Decodable {
        struct Route: Decodable { let id: String? }
        struct Destination: Decodable { let name: String? }
        let route: Route?
        let destination: Destination?
        let directionId: Bool?
    }

    var trains: [SubwayBoard.Train] {
        stopTimes.compactMap { stop in
            guard let at = stop.arrival?.time ?? stop.departure?.time, at > 0 else { return nil }
            let trip = stop.trip
            let fallback = trip?.directionId == true ? "Uptown" : "Downtown"
            let headsign = [stop.headsign, trip?.destination?.name].compactMap { $0 }.first { !$0.isEmpty }
            let direction = (headsign ?? fallback).components(separatedBy: " & ")[0]
            return SubwayBoard.Train(
                route: Self.routeName(trip?.route?.id),
                direction: String(direction.prefix(64)),
                at: at
            )
        }.sorted { $0.at < $1.at }
    }

    private static func routeName(_ id: String?) -> String {
        guard let id, !id.isEmpty else { return "?" }
        if ["GS", "FS", "H"].contains(id) { return "S" }
        let route = id.hasSuffix("X") ? String(id.dropLast()) : id
        return route.count <= 2 ? route : "?"
    }

    static func url(for id: String) throws -> URL {
        let base = "https://realtimerail.nyc/transiter/v0.6/systems/us-ny-subway/stops/"
        let query = "skip_service_maps=true&skip_alerts=true&skip_transfers=true"
        guard let url = URL(string: "\(base)\(id)?\(query)") else { throw URLError(.badURL) }
        return url
    }

    static func fetch(_ url: URL) async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 5
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 1_048_576 else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return data
    }
}
