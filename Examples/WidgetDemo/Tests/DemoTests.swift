import CoreLocation
import Foundation
import OpenUIExecute
import XCTest
@testable import DynamicWidgetKit
@testable import WidgetDemo

final class DemoTests: XCTestCase {
    func testSharedContainer() throws {
        XCTAssertNoThrow(try Demo.store().documents())
    }

    @MainActor
    func testDemoHostLocationProviderUsesSimulatorLocation() async throws {
        let locationManager = CLLocationManager()
        guard locationManager.authorizationStatus == .authorizedAlways
                || locationManager.authorizationStatus == .authorizedWhenInUse else {
            throw XCTSkip("Grant simulator location permission to run this smoke test.")
        }
        let host = try Demo.host()
        let program = WidgetProgram(
            programKey: "location-smoke-\(UUID().uuidString.lowercased())",
            revision: 2,
            title: "Location smoke test",
            summary: "",
            permissions: ["location"],
            families: ["small", "medium", "large"],
            refresh: "locate",
            layout: """
                $latitude = 0
                $longitude = 0
                $accuracy = 0
                root = Widget([Text("Location")])
                """,
            actions: """
                async function locate(ctx) {
                    const fix = await location();
                    ctx.state.latitude = fix.latitude;
                    ctx.state.longitude = fix.longitude;
                    ctx.state.accuracy = fix.accuracy;
                    return ctx.state;
                }
                """,
            initialState: [
                "latitude": .number(0),
                "longitude": .number(0),
                "accuracy": .number(0)
            ]
        )
        let runtime = try WidgetRuntime(program: program)
        let document = try host.store.install(
            program: program, digest: UUID().uuidString, defaults: runtime.defaults
        )
        defer { try? host.store.remove(id: document.id) }

        let refreshed = try await host.refresh(
            documentKey: document.id,
            revision: program.revision,
            now: document.updatedAt.addingTimeInterval(301)
        )
        let updated = try XCTUnwrap(refreshed)
        guard case .number(let latitude)? = updated.state["latitude"],
              case .number(let longitude)? = updated.state["longitude"] else {
            return XCTFail("The location action did not return coordinates.")
        }
        let referenceLatitude = 40.6782
        let latitudeError = (latitude - referenceLatitude) * 111_320
        let longitudeError = (longitude + 73.9442) * 111_320 * cos(referenceLatitude * .pi / 180)
        guard hypot(latitudeError, longitudeError) < 1_000 else {
            throw XCTSkip("Set the iOS simulator location to the Brooklyn smoke-test coordinate.")
        }
    }

    func testProgramLayoutsRenderForEveryFamily() throws {
        let programs = try XCTUnwrap(Bundle(for: DemoTests.self).resourceURL).appending(path: "Programs")
        for key in ["counter", "travel", "subway"] {
            let directory = programs.appending(path: key)
            let manifest = try JSONDecoder().decode(
                ProgramManifest.self,
                from: Data(contentsOf: directory.appending(path: "program.json"))
            )
            let program = WidgetProgram(
                programKey: manifest.programKey, revision: manifest.revision, title: manifest.title,
                summary: manifest.summary, permissions: manifest.permissions, network: manifest.network,
                families: manifest.families, refresh: manifest.refresh,
                libraryVersion: manifest.libraryVersion, languageVersion: manifest.languageVersion,
                layout: try String(contentsOf: directory.appending(path: "layout.openui"), encoding: .utf8),
                actions: try String(contentsOf: directory.appending(path: "actions.js"), encoding: .utf8),
                initialState: try JSONDecoder().decode(
                    WidgetState.self, from: Data(contentsOf: directory.appending(path: "state.json"))
                )
            )
            let runtime = try WidgetRuntime(program: program)
            for family in manifest.families {
                _ = try runtime.render(state: runtime.defaults, family: family)
            }
        }
    }

    func testSubwayFamilyLayoutsUseCappedTrainLists() throws {
        let resources = try XCTUnwrap(Bundle(for: DemoTests.self).resourceURL)
        let directory = resources.appending(path: "Programs/subway")
        let manifest = try JSONDecoder().decode(
            ProgramManifest.self,
            from: Data(contentsOf: directory.appending(path: "program.json"))
        )
        let program = WidgetProgram(
            programKey: manifest.programKey, revision: manifest.revision, title: manifest.title,
            summary: manifest.summary, permissions: manifest.permissions, network: manifest.network,
            families: manifest.families, refresh: manifest.refresh,
            libraryVersion: manifest.libraryVersion, languageVersion: manifest.languageVersion,
            layout: try String(contentsOf: directory.appending(path: "layout.openui"), encoding: .utf8),
            actions: try String(contentsOf: directory.appending(path: "actions.js"), encoding: .utf8),
            initialState: try JSONDecoder().decode(
                WidgetState.self, from: Data(contentsOf: directory.appending(path: "state.json"))
            )
        )
        let runtime = try WidgetRuntime(program: program)
        let trains: [[String: Any]] = (0..<12).map { index in
            [
                "route": "A", "color": "#0039A6", "textColor": "#FFFFFF",
                "destination": "Fulton St", "at": Date.now.timeIntervalSince1970 + Double(index * 60)
            ]
        }
        let groups: [[String: Any]] = (0..<4).map { index in
            [
                "direction": "Direction \(index)",
                "trains": Array(trains[(index * 3)..<(index * 3 + 3)])
            ]
        }
        let mediumGroups: [[String: Any]] = groups.prefix(2).map { group in
            let groupTrains = group["trains"] as? [[String: Any]] ?? []
            return [
                "direction": group["direction"] ?? "",
                "trains": Array(groupTrains.prefix(2))
            ]
        }
        let stateData = try JSONSerialization.data(withJSONObject: [
            "station": "Kingston-Throop Avs",
            "lines": [["route": "A", "color": "#0039A6", "textColor": "#FFFFFF"]],
            "updated": 0,
            "vacation": false,
            "failed": false,
            "groups": groups,
            "mediumGroups": mediumGroups,
            "soon": Array(trains.prefix(2))
        ] as [String: Any])
        let state = try JSONDecoder().decode(WidgetState.self, from: stateData)

        let families = ["small", "medium", "large"]
        for family in families {
            XCTAssertNoThrow(try runtime.render(state: state, family: family))
        }
    }

    @MainActor
    func testIntentReplayUsesTheInstalledProgram() async throws {
        let group = try XCTUnwrap(FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Demo.group))
        let database = group.appending(path: UUID().uuidString + ".sqlite")
        defer { try? FileManager.default.removeItem(at: database) }
        func connection() throws -> WidgetStore { try WidgetStore(url: database, account: "tests") }
        WidgetHost.register { WidgetHost(store: try connection(), displayKind: Demo.display) }
        defer { WidgetHost.register(Demo.host) }

        let counterProgram = WidgetProgram(
            programKey: "counter", revision: 2, title: "Counter", summary: "",
            permissions: [], families: ["small", "medium", "large"],
            layout: """
                $count = 41
                add = Button("Add one", @Set($count, $count + 1))
                root = Widget([Metric("Count", $count), add])
                """,
            actions: "", initialState: ["count": .number(41)]
        )
        let travelProgram = WidgetProgram(
            programKey: "travel", revision: 2, title: "Travel", summary: "",
            permissions: [], families: ["small", "medium", "large"],
            layout: """
                $passport = false
                toggle = Button("Passport", @Set($passport, !$passport))
                clear = Button("Clear", @Execute("clear"))
                root = Widget([toggle, clear])
                """,
            actions: "function clear(ctx) { ctx.state.passport = false; }",
            initialState: ["passport": .bool(false)]
        )
        let familyProgram = WidgetProgram(
            programKey: "family", revision: 2, title: "Family", summary: "",
            permissions: [], families: ["small", "medium", "large"],
            layout: """
                $count = 0
                run = Button("Run", @Set($count, $count + 1), "primary", "plus", false,
                             $family == "small" ? false : true)
                root = Widget([run])
                """,
            actions: "", initialState: ["count": .number(0)]
        )
        func install(_ program: WidgetProgram) throws -> WidgetDocument {
            let runtime = try WidgetRuntime(program: program)
            return try connection().install(program: program, digest: UUID().uuidString, defaults: runtime.defaults)
        }
        let counter = try install(counterProgram)
        let travel = try install(travelProgram)
        let family = try install(familyProgram)
        _ = try await ExecuteWidgetAction(
            documentKey: counter.id, revision: 2, actionKey: "add"
        ).perform()
        XCTAssertEqual(try connection().document(id: counter.id)?.state["count"], .number(42))

        _ = try await ExecuteWidgetAction(
            documentKey: travel.id, revision: 2, actionKey: "toggle"
        ).perform()
        XCTAssertEqual(try connection().document(id: travel.id)?.state["passport"], .bool(true))
        _ = try await ExecuteWidgetAction(
            documentKey: travel.id, revision: 2, actionKey: "clear"
        ).perform()
        XCTAssertEqual(try connection().document(id: travel.id)?.state["passport"], .bool(false))
        do {
            _ = try await ExecuteWidgetAction(
                documentKey: family.id, revision: 2, actionKey: "run", family: "small"
            ).perform()
            XCTFail("A button disabled for the widget family must not execute.")
        } catch {}
        XCTAssertEqual(try connection().document(id: family.id)?.state["count"], .number(0))
        _ = try await ExecuteWidgetAction(
            documentKey: family.id, revision: 2, actionKey: "run", family: "large"
        ).perform()
        XCTAssertEqual(try connection().document(id: family.id)?.state["count"], .number(1))
    }

    func testSubwayActionsKeepCoordinatesOnDevice() async throws {
        let resources = try XCTUnwrap(Bundle(for: DemoTests.self).resourceURL)
        let directory = resources.appending(path: "Programs/subway")
        let script = try String(contentsOf: directory.appending(path: "actions.js"), encoding: .utf8)
        let fixture = try Data(contentsOf: resources.appending(path: "transiter.json"))
        let host = SubwayFixtureHost(response: fixture)
        let result = try await JavaScriptActions.run(
            script: script,
            function: "refresh",
            state: OpenUIExecute.JSON.object([:]),
            host: host
        )
        guard case .object(let state) = result,
              case .string(let station)? = state["station"],
              case .array(let lines)? = state["lines"],
              case .array(let groups)? = state["groups"],
              case .array(let mediumGroups)? = state["mediumGroups"],
              case .array(let soon)? = state["soon"] else {
            return XCTFail("The example action did not return subway state.")
        }
        XCTAssertEqual(station, "Kingston-Throop Avs")
        XCTAssertFalse(groups.isEmpty)
        XCTAssertLessThanOrEqual(groups.count, 4)
        XCTAssertLessThanOrEqual(mediumGroups.count, 2)
        XCTAssertLessThanOrEqual(soon.count, 2)
        let soonTimes = soon.compactMap { value -> Double? in
            guard case .object(let train) = value,
                  case .number(let at)? = train["at"] else { return nil }
            return at
        }
        XCTAssertEqual(soonTimes, soonTimes.sorted())
        guard case .object(let line)? = lines.first,
              case .string(let color)? = line["color"],
              case .string(let textColor)? = line["textColor"],
              case .object(let group)? = groups.first,
              case .array(let trains)? = group["trains"],
              case .object(let train)? = trains.first,
              case .string(let trainTextColor)? = train["textColor"] else {
            return XCTFail("Route color data was not returned for the layout.")
        }
        XCTAssertFalse(color.isEmpty)
        XCTAssertFalse(textColor.isEmpty)
        XCTAssertFalse(trainTextColor.isEmpty)
        for groupValue in mediumGroups {
            guard case .object(let group) = groupValue,
                  case .array(let trains)? = group["trains"] else {
                return XCTFail("The medium groups did not contain train lists.")
            }
            XCTAssertLessThanOrEqual(trains.count, 2)
        }
        for groupValue in groups {
            guard case .object(let group) = groupValue,
                  case .array(let trains)? = group["trains"] else {
                return XCTFail("The groups did not contain train lists.")
            }
            XCTAssertLessThanOrEqual(trains.count, 3)
        }
        let urls = await host.requestURLs()
        XCTAssertEqual(urls.count, 1)
        XCTAssertEqual(urls.first?.host, "realtimerail.nyc")
        XCTAssertEqual(urls.first?.lastPathComponent, "A47")
        XCTAssertFalse(urls.first?.absoluteString.contains("40.6782") == true)
        XCTAssertFalse(urls.first?.absoluteString.contains("-73.9442") == true)
        let encoded = String(decoding: try result.encoded(), as: UTF8.self)
        XCTAssertFalse(encoded.contains("40.6782"))
        XCTAssertFalse(encoded.contains("-73.9442"))

        let manifest = try JSONDecoder().decode(
            ProgramManifest.self,
            from: Data(contentsOf: directory.appending(path: "program.json"))
        )
        let program = WidgetProgram(
            programKey: manifest.programKey, revision: manifest.revision, title: manifest.title,
            summary: manifest.summary, permissions: manifest.permissions, network: manifest.network,
            families: manifest.families, refresh: manifest.refresh,
            libraryVersion: manifest.libraryVersion, languageVersion: manifest.languageVersion,
            layout: try String(contentsOf: directory.appending(path: "layout.openui"), encoding: .utf8),
            actions: script,
            initialState: try JSONDecoder().decode(
                WidgetState.self, from: Data(contentsOf: directory.appending(path: "state.json"))
            )
        )
        let runtime = try WidgetRuntime(program: program)
        let refreshedState = try JSONDecoder().decode(WidgetState.self, from: result.encoded())
        for family in ["small", "medium", "large"] {
            let tree = try runtime.render(state: refreshedState, family: family)
            var pending = [tree]
            var countdowns = 0
            while let element = pending.popLast() {
                if element.typeName == "Countdown" { countdowns += 1 }
                pending.append(contentsOf: element.childElements)
            }
            if family == "small" {
                XCTAssertEqual(countdowns, 2)
            } else {
                XCTAssertGreaterThan(countdowns, 0)
            }
        }
    }
}

private struct ProgramManifest: Decodable {
    let programKey: String
    let revision: Int
    let title: String
    let summary: String
    let permissions: [String]
    let network: [String]
    let families: [String]
    let refresh: String?
    let libraryVersion: Int
    let languageVersion: String
}

private actor SubwayFixtureHost: ExecuteHost {
    private let response: Data
    private var urls = [URL]()

    init(response: Data) { self.response = response }

    func fetch(_ request: URLRequest) async throws -> ExecuteResponse {
        if let url = request.url { urls.append(url) }
        return ExecuteResponse(status: 200, headers: ["content-type": "application/json"], body: response)
    }

    func location() async throws -> ExecuteCoordinate {
        ExecuteCoordinate(latitude: 40.6782, longitude: -73.9442, accuracy: 5)
    }

    func requestURLs() -> [URL] { urls }
}
