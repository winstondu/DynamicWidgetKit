import SwiftUI

public struct SubwayBoard: Codable, Sendable {
    public struct Train: Codable, Sendable {
        public let route: String
        public let direction: String
        public let at: Int

        public init(route: String, direction: String, at: Int) {
            self.route = route
            self.direction = direction
            self.at = at
        }
    }

    public let name: String
    public let updated: Int
    public let vacation: Bool
    public let failed: Bool
    public let trains: [Train]

    public init(name: String, updated: Int, vacation: Bool, failed: Bool, trains: [Train]) {
        self.name = name
        self.updated = updated
        self.vacation = vacation
        self.failed = failed
        self.trains = trains
    }

    func groups(at date: Date) -> [[Train]] {
        let sorted = trains.filter { Double($0.at) >= date.timeIntervalSince1970 }
            .sorted { $0.at < $1.at }
        let groups = Dictionary(grouping: sorted) { [$0.route, $0.direction] }
        return groups.values.sorted { $0[0].at < $1[0].at }
    }
}

public struct SubwayView: View {
    private let board: SubwayBoard?
    private let compact: Bool
    private let large: Bool
    private let now: Date

    private var title: String {
        guard let board, !board.name.isEmpty else { return "NYC Subway" }
        return board.name
    }

    public init(value: String, compact: Bool, large: Bool, now: Date = .now) {
        self.board = try? JSONDecoder().decode(SubwayBoard.self, from: Data(value.utf8))
        self.compact = compact
        self.large = large
        self.now = now
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: large ? 12 : 5) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: compact ? 15 : large ? 25 : 20, weight: .bold))
                    .minimumScaleFactor(0.65)
                Spacer(minLength: 0)
                if let board, !compact, board.updated > 0 {
                    Text(Date(timeIntervalSince1970: Double(board.updated)), style: .relative)
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        .fixedSize()
                }
                if board?.failed == true {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                        .accessibilityLabel("Refresh failed")
                }
            }
            .padding(.trailing, 34)
            .frame(height: 30)
            let rows = board?.groups(at: now) ?? []
            if rows.isEmpty {
                VStack(spacing: 5) {
                    Image(systemName: board?.vacation == true ? "airplane" : "tram.fill")
                        .font(.system(size: large ? 42 : 26))
                        .foregroundStyle(.yellow)
                    Text(message).font(.subheadline.bold()).lineLimit(2)
                        .multilineTextAlignment(.center).minimumScaleFactor(0.75)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ForEach(0..<min(large ? 4 : 2, rows.count), id: \.self) { index in
                    row(rows[index])
                }
            }
        }
        .lineLimit(1)
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.black)
    }

    private var message: String {
        if board?.vacation == true { return "Have a good vacation" }
        if board?.failed == true { return "Arrivals unavailable" }
        return board == nil ? "Refresh for next trains" : "No trains listed"
    }

    private func row(_ trains: [SubwayBoard.Train]) -> some View {
        let first = trains[0]
        let date = Date(timeIntervalSince1970: Double(first.at))
        return HStack(spacing: compact ? 5 : 9) {
            bullet(first.route)
            VStack(alignment: .leading, spacing: 3) {
                if compact { timer(date) }
                Text(first.direction).font(.system(size: compact ? 12 : large ? 17 : 15, weight: .semibold))
                    .minimumScaleFactor(0.8)
                if large { later(trains) }
            }
            Spacer(minLength: 0)
            if !compact {
                if !large { later(trains) }
                timer(date)
            }
        }.frame(maxHeight: .infinity)
    }

    private func timer(_ date: Date) -> some View {
        Text(timerInterval: min(now, date)...date, countsDown: true)
            .font(.system(size: large ? 19 : compact ? 13 : 15, weight: .bold))
            .monospacedDigit().multilineTextAlignment(compact ? .leading : .trailing)
            .frame(width: large ? 77 : 58)
    }

    private func later(_ trains: [SubwayBoard.Train]) -> some View {
        let times = trains.dropFirst().prefix(large ? 2 : 1).map {
            Date(timeIntervalSince1970: Double($0.at)).formatted(date: .omitted, time: .shortened)
        }
        return Text(times.isEmpty ? (large ? "No later train listed" : "") : "Then " + times.joined(separator: ", "))
            .font(large ? .subheadline : .caption).foregroundStyle(.secondary).fixedSize()
    }

    private func bullet(_ route: String) -> some View {
        let colors: [String: Int] = ["123": 0xEE352E, "456": 0x00933C, "7": 0xB933AD,
                                    "ACE": 0x0039A6, "BDFM": 0xFF6319, "G": 0x6CBE45,
                                    "JZ": 0x996633, "L": 0xA7A9AC, "NQRW": 0xFCCC0A]
        let hex = route == "SI" ? 0x0039A6 : colors.first { $0.key.contains(route) }?.value ?? 0x808183
        let fill = Color(red: Double(hex >> 16) / 255, green: Double((hex >> 8) & 255) / 255,
                         blue: Double(hex & 255) / 255)
        return Text(route).font(.system(size: route.count > 1 ? 12 : 17, weight: .bold))
            .foregroundStyle("NQRWLGBDFM".contains(route) ? .black : .white)
            .frame(width: large ? 33 : 26, height: large ? 33 : 26)
            .background(fill, in: Circle())
            .accessibilityLabel(route == "S" ? "Shuttle" : "\(route) train")
    }
}
