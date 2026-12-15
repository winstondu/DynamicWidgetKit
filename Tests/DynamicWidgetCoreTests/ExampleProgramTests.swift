import Foundation
import Testing
@testable import DynamicWidgetCore

/// The bundled programs in `Examples/Programs`, loaded the way the catalog publishes them.
@Suite struct ExampleProgramTests {
    static let keys = ["counter", "travel", "subway"]

    @Test(arguments: keys) func loadsWithinLimitsAndRendersEveryFamily(key: String) throws {
        let program = try examples(key)
        #expect(program.programKey == key)
        #expect(program.kitVersion == WidgetProgram.kitVersion)
        #expect(try JSONEncoder().encode(program).count <= WidgetProgram.Limit.bundle)
        let runtime = try WidgetRuntime(program: program)
        #expect(program.families == WidgetProgram.Family.allCases)
        for family in program.families {
            _ = try runtime.render(state: [:], family: family)
        }
    }

    // MARK: Counter

    @Test func counterAddsAndResets() async throws {
        let runtime = try WidgetRuntime(program: try examples("counter"))
        #expect(runtime.defaults == ["count": 0])
        #expect(try runtime.render(state: [:], family: .small).texts == ["Count", "0"])
        let medium = try runtime.render(state: [:], family: .medium)
        #expect(medium.texts == ["Count", "0", "Add one", "Reset"])
        #expect(medium.buttons.map(\.id) == ["add", "reset"])

        let added = try await runtime.perform("add", state: ["count": 1], family: .small, execute: noScript)
        #expect(added.state == ["count": 2])
        #expect(!added.ranScript)
        #expect(try runtime.render(state: added.state, family: .large).texts.prefix(2) == ["Count", "2"])
        let reset = try await runtime.perform("reset", state: ["count": 50], family: .large, execute: noScript)
        #expect(reset.state == ["count": 0])
    }

    // MARK: Travel

    @Test func travelTogglesItems() async throws {
        let runtime = try WidgetRuntime(program: try examples("travel"))
        #expect(runtime.scriptFunctions == ["clear"])
        let medium = try runtime.render(state: [:], family: .medium)
        #expect(medium.texts == ["Ready to fly?", "Clear list", "0 of 3 packed", "Passport", "Charger", "Wallet"])
        #expect(medium.buttons.map(\.id) == ["clear", "passport", "charger", "wallet"])
        #expect(try runtime.render(state: [:], family: .small).texts == ["Trip prep", "0 of 3 packed"])

        let toggled = try await runtime.perform("passport", state: [:], family: .small, execute: noScript)
        #expect(toggled.state == ["passport": true, "charger": false, "wallet": false])
        let after = try runtime.render(state: toggled.state, family: .large)
        #expect(after.texts.contains("1 of 3 packed"))
        #expect(after.icons.contains("checkmark"))
        let untoggled = try await runtime.perform("passport", state: toggled.state, family: .medium, execute: noScript)
        #expect(untoggled.state["passport"] == false)
    }

    @Test func travelClearRunsTheScript() async throws {
        let runtime = try WidgetRuntime(program: try examples("travel"))
        let packed: WidgetState = ["passport": true, "charger": true, "wallet": true]
        #expect(try runtime.render(state: packed, family: .medium).texts.contains("3 of 3 packed"))
        var calls: [String] = []
        let result = try await runtime.perform("clear", state: packed, family: .medium) { call, state in
            calls.append(call.function)
            #expect(state == packed)
            return ["passport": false, "charger": false, "wallet": false]
        }
        #expect(calls == ["clear"])
        #expect(result.ranScript)
        #expect(result.state == ["passport": false, "charger": false, "wallet": false])
    }

    // MARK: Subway

    /// The layout sees this as `$now` in Unix milliseconds; subway state keeps times in Unix seconds.
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func subwayRefreshRunsTheScript() async throws {
        let runtime = try WidgetRuntime(program: try examples("subway"))
        #expect(runtime.scriptFunctions == ["refresh"])
        for family in WidgetProgram.Family.allCases {
            let empty = try runtime.render(state: [:], family: family, now: Self.now)
            #expect(empty.buttons.map(\.id) == ["refresh"])
            #expect(empty.texts == ["Nearby subway", "Tap refresh to find the nearest station"])
            var calls: [String] = []
            let result = try await runtime.perform("refresh", state: [:], family: family, now: Self.now) { call, _ in
                calls.append(call.function)
                return Self.filledSubway
            }
            #expect(calls == ["refresh"])
            #expect(result.ranScript)
            #expect(result.state["station"] == "Jay St-MetroTech")
        }
    }

    @Test func subwayShowsArrivalsInEveryFamily() throws {
        let runtime = try WidgetRuntime(program: try examples("subway"))
        let state = try runtime.state(adopting: Self.filledSubway)
        let small = try runtime.render(state: state, family: .small, now: Self.now)
        // Route badges, then the station, then the two soonest trains: 20 s is "Now", 31 s rounds up to 1 min.
        #expect(small.texts == ["A", "C", "N", "Jay St-MetroTech", "A", "Now", "N", "1", "m"])
        #expect(small.times.isEmpty)
        let rows = ["Manhattan", "A", "Manhattan", "Now", "C", "168 St", "16", "m",
                    "Brooklyn", "N", "Coney Island", "1", "m"]
        for family in [WidgetProgram.Family.medium, .large] {
            let node = try runtime.render(state: state, family: family, now: Self.now)
            #expect(node.texts == ["Jay St-MetroTech"] + rows)
            // `updated` is stored in seconds; the layout passes it to Time in milliseconds.
            #expect(node.times == [Date(timeIntervalSince1970: Self.now.timeIntervalSince1970 - 60)])
            #expect(node.buttons.map(\.id) == ["refresh"])
        }
        // A minute later the 31 s train is due and the 16 min train is 15 min away.
        let later = try runtime.render(state: state, family: .medium, now: Self.now.addingTimeInterval(60))
        #expect(later.texts.contains("15"))
        #expect(later.texts.filter { $0 == "Now" }.count == 2)
    }

    @Test func subwayStylesBadgesAndTheDarkRoot() throws {
        let runtime = try WidgetRuntime(program: try examples("subway"))
        let state = try runtime.state(adopting: Self.filledSubway)
        for (family, diameter) in [(WidgetProgram.Family.small, 18.0), (.medium, 18), (.large, 24)] {
            let root = try runtime.render(state: state, family: family, now: Self.now)
            #expect(root.style.scheme == .dark)
            #expect(root.style.background == WidgetColor("#000000"))
            let badge = try #require(root.descendants.first { $0.kind == .text("N") })
            #expect(badge.style.background == WidgetColor("#FCCC0A"))
            #expect(badge.style.color == WidgetColor("#111111"))
            #expect(badge.style.minWidth == diameter && badge.style.minHeight == diameter)
            #expect(badge.style.radius == .points(diameter / 2) && badge.style.paddingX == 0)
        }
    }

    @Test func subwayShowsVacationAndFailure() throws {
        let runtime = try WidgetRuntime(program: try examples("subway"))
        let updated = JSONValue.number(Self.now.timeIntervalSince1970)
        let vacation = try runtime.state(adopting: ["vacation": true, "updated": updated])
        var failed = Self.filledSubway
        failed["failed"] = true
        failed = try runtime.state(adopting: failed)
        let freshFailure = try runtime.state(adopting: ["failed": true, "updated": updated])
        for family in WidgetProgram.Family.allCases {
            let away = try runtime.render(state: vacation, family: family, now: Self.now)
            #expect(away.texts == ["Nearby subway", "Vacation mode — you're far from NYC"])
            let stale = try runtime.render(state: failed, family: family, now: Self.now)
            #expect(stale.texts.last == "Arrivals unavailable — tap refresh")
            #expect(!stale.texts.contains("Now"))
            let none = try runtime.render(state: freshFailure, family: family, now: Self.now)
            #expect(none.texts == ["Nearby subway", "Arrivals unavailable — tap refresh"])
            #expect(none.buttons.map(\.id) == ["refresh"])
        }
    }

    /// The state `refresh` in actions.js returns for a station with two directions, with `updated` and
    /// each train's `at` in Unix seconds.
    static let filledSubway: WidgetState = {
        let at = now.timeIntervalSince1970
        func train(_ route: String, _ destination: String, in seconds: Double) -> JSONValue {
            let color: JSONValue = route == "N" ? "#FCCC0A" : "#0039A6"
            return ["route": .string(route), "color": color, "textColor": route == "N" ? "#111111" : "#FFFFFF",
                    "destination": .string(destination), "at": .number(at + seconds)]
        }
        func line(_ route: String) -> JSONValue {
            ["route": .string(route), "color": route == "N" ? "#FCCC0A" : "#0039A6",
             "textColor": route == "N" ? "#111111" : "#FFFFFF"]
        }
        let manhattan = [train("A", "", in: 20), train("C", "168 St", in: 16 * 60)]
        let brooklyn = [train("N", "Coney Island", in: 31)]
        let groups: [JSONValue] = [["direction": "Manhattan", "trains": .array(manhattan)],
                                   ["direction": "Brooklyn", "trains": .array(brooklyn)]]
        func withDirection(_ train: JSONValue, _ direction: String) -> JSONValue {
            var object = train.objectValue ?? [:]
            object["direction"] = .string(direction)
            return .object(object)
        }
        return [
            "station": "Jay St-MetroTech",
            "lines": [line("A"), line("C"), line("N")],
            "updated": .number(at - 60),
            "vacation": false,
            "failed": false,
            "groups": .array(groups),
            "mediumGroups": [["direction": "Manhattan", "trains": .array(manhattan)],
                             ["direction": "Brooklyn", "divider": true, "trains": .array(brooklyn)]],
            "soon": [withDirection(manhattan[0], "Manhattan"), withDirection(brooklyn[0], "Brooklyn")],
            "largeColumns": [[groups[0]], [groups[1]]]
        ]
    }()
}

private func noScript(_ call: ScriptCall, _ state: WidgetState) throws -> WidgetState {
    Issue.record("unexpected script call \(call.function)")
    return state
}

/// Reads `Examples/Programs/<key>/` into a program, as the catalog bundles it.
private func examples(_ key: String) throws -> WidgetProgram {
    struct Manifest: Decodable {
        let programKey: String
        let revision: Int
        let title: String
        let summary: String
        let permissions: [String]
        let network: [String]
        let families: [WidgetProgram.Family]
        let refresh: String?
        let kitVersion: Int
    }
    let directory = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../Examples/Programs/\(key)", directoryHint: .isDirectory)
    func read(_ name: String) throws -> Data { try Data(contentsOf: directory.appending(path: name)) }
    let manifest = try JSONDecoder().decode(Manifest.self, from: read("program.json"))
    let files = WidgetProgram.Files(layout: String(decoding: try read("layout.openui"), as: UTF8.self),
                                    actions: String(decoding: try read("actions.js"), as: UTF8.self),
                                    state: try JSONDecoder().decode(WidgetState.self, from: read("state.json")))
    return WidgetProgram(programKey: manifest.programKey, revision: manifest.revision, title: manifest.title,
                         summary: manifest.summary, permissions: manifest.permissions, network: manifest.network,
                         families: manifest.families, refresh: manifest.refresh,
                         kitVersion: manifest.kitVersion, files: files)
}

private extension WidgetNode {
    var icons: [String] {
        descendants.compactMap { if case .icon(let name) = $0.kind { name } else { nil } }
    }

    var times: [Date] {
        descendants.compactMap { if case .time(let date, _) = $0.kind { date } else { nil } }
    }
}
