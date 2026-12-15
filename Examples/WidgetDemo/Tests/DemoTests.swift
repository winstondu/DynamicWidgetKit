import CoreFoundation
import CoreLocation
import Foundation
import OpenUILang
import SwiftUI
import UIKit
import WidgetKit
import XCTest
@testable import DynamicWidgetKit
@testable import WidgetDemo
import DynamicWidgetKitIntents

final class DemoTests: XCTestCase {
    func testSharedContainer() throws {
        XCTAssertNoThrow(try Demo.store().documents())
    }

    func testDemoGroupResolutionWithoutAnAppGroupEntitlement() throws {
        let configured = Bundle.main.object(forInfoDictionaryKey: "DemoAppGroup") as? String ?? ""
        print("APP_GROUP_DIAGNOSTIC configured=\(configured.isEmpty ? "<empty>" : configured) resolved=\(Demo.group != nil)")
        XCTAssertNil(Demo.group, "An App Group without an entitlement should not resolve: \(configured)")
        XCTAssertNoThrow(try Demo.folder())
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
            permissions: ["location"],
            refresh: "locate",
            files: .init(
                layout: """
                    $latitude = 0
                    $longitude = 0
                    $accuracy = 0
                    root = Widget([Text("Location " + $latitude + ", " + $longitude + " ± " + $accuracy)])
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
                state: ["latitude": 0, "longitude": 0, "accuracy": 0]
            )
        )
        let document = try await host.install(program, digest: UUID().uuidString)
        defer { try? host.store.remove(id: document.id) }

        let refreshed = try await host.refresh(documentID: document.id, now: document.updatedAt.addingTimeInterval(301))
        let updated = try XCTUnwrap(refreshed)
        guard let latitude = updated.state["latitude"]?.numberValue,
              let longitude = updated.state["longitude"]?.numberValue else {
            return XCTFail("The location action did not return coordinates.")
        }
        let referenceLatitude = 40.6782
        let latitudeError = (latitude - referenceLatitude) * 111_320
        let longitudeError = (longitude + 73.9442) * 111_320 * cos(referenceLatitude * .pi / 180)
        guard hypot(latitudeError, longitudeError) < 1_000 else {
            throw XCTSkip("Set the iOS simulator location to the Brooklyn smoke-test coordinate.")
        }
    }

    func testProgramLayoutsRenderForEveryFamily() async throws {
        for key in ["counter", "travel", "subway"] {
            let program = try loadProgram(key)
            switch key {
            case "counter": XCTAssertEqual(program.revision, 5)
            case "travel": XCTAssertEqual(program.revision, 4)
            default: XCTAssertEqual(program.revision, 6)
            }
            if key == "subway" {
                let functions = try await ProgramScript.functionNames(in: program.files.actions)
                XCTAssertTrue(functions.contains("refresh"))
            }
            let runtime: WidgetRuntime
            do {
                runtime = try WidgetRuntime(program: program, language: .kit())
            } catch {
                XCTFail("\(key) program failed validation: \(error)")
                continue
            }
            for family in program.families {
                _ = try runtime.evaluate(state: runtime.defaults, family: family)
            }
        }
    }

    func testSubwayFamilyLayoutsUseCappedTrainLists() throws {
        let program = try loadProgram("subway")
        XCTAssertEqual(program.revision, 6)
        let runtime = try WidgetRuntime(program: program, language: .kit())
        let now = Date.now
        let trains: [[String: Any]] = (0..<16).map { index in
            [
                "route": "A", "color": "#0039A6", "textColor": "#FFFFFF",
                "destination": "Fulton St", "at": now.timeIntervalSince1970 + Double(index * 60)
            ]
        }
        let groups: [[String: Any]] = (0..<4).map { index in
            [
                "direction": "Direction \(index)",
                "trains": Array(trains[(index * 4)..<(index * 4 + 4)])
            ]
        }
        let mediumGroups: [[String: Any]] = groups.prefix(2).enumerated().map { index, group in
            let groupTrains = group["trains"] as? [[String: Any]] ?? []
            var mediumGroup: [String: Any] = [
                "direction": group["direction"] ?? "",
                "trains": Array(groupTrains.prefix(3))
            ]
            if index == 1 { mediumGroup["divider"] = true }
            return mediumGroup
        }
        let largeColumns = [[groups[0], groups[2]], [groups[1], groups[3]]]
        let stateData = try JSONSerialization.data(withJSONObject: [
            "station": "Kingston-Throop Avs",
            "lines": [["route": "A", "color": "#0039A6", "textColor": "#FFFFFF"]],
            "updated": 0,
            "vacation": false,
            "failed": false,
            "groups": groups,
            "mediumGroups": mediumGroups,
            "soon": Array(trains.prefix(2)),
            "largeColumns": largeColumns
        ] as [String: Any])
        let state = try JSONDecoder().decode(WidgetState.self, from: stateData)

        for family in WidgetProgram.Family.allCases {
            let tree = try runtime.evaluate(state: state, family: family, now: now)
            switch family {
            case .small: XCTAssertEqual(tree.arrivalCount, 2)
            case .medium: XCTAssertEqual(tree.arrivalCount, 6)
            case .large: XCTAssertEqual(tree.arrivalCount, 16)
            }
            XCTAssertEqual(tree.dividerCount, family == .medium ? 1 : 0)
        }
    }

    @MainActor
    func testIntentReplayUsesTheInstalledProgram() async throws {
        let database = try Demo.folder().appending(path: UUID().uuidString + ".sqlite")
        defer { try? FileManager.default.removeItem(at: database) }
        func connection() throws -> WidgetStore { try WidgetStore(url: database, account: "tests") }
        WidgetHost.register { [database] in
            WidgetHost(store: try WidgetStore(url: database, account: "tests"), kind: Demo.display)
        }
        defer { WidgetHost.register { try Demo.host() } }

        let counterProgram = WidgetProgram(
            programKey: "counter", revision: 4, title: "Counter",
            files: .init(
                layout: """
                    $count = 0
                    add = Button("Add one", @Set($count, $count + 1))
                    root = Widget([Text("Count"), Text("" + $count), add])
                    """,
                state: ["count": 0]
            )
        )
        let travelProgram = WidgetProgram(
            programKey: "travel", revision: 3, title: "Travel",
            files: .init(
                layout: """
                    $passport = false
                    toggle = Button("Passport", @Set($passport, !$passport))
                    clear = Button("Clear", @Execute("clear"))
                    root = Widget([toggle, clear])
                    """,
                actions: "function clear(ctx) { ctx.state.passport = false; }",
                state: ["passport": false]
            )
        )
        let familyProgram = WidgetProgram(
            programKey: "family", revision: 2, title: "Family",
            files: .init(
                layout: """
                    $count = 0
                    run = Button("Run", @Set($count, $count + 1), null, null, null, null, $family == "small")
                    root = Widget([Text("" + $count), run])
                    """,
                state: ["count": 0]
            )
        )
        let host = try WidgetHost.current()
        let counter = try await host.install(counterProgram, digest: UUID().uuidString)
        let travel = try await host.install(travelProgram, digest: UUID().uuidString)
        let family = try await host.install(familyProgram, digest: UUID().uuidString)
        XCTAssertEqual(try connection().document(id: counter.id)?.state["count"], 0)
        let add = try intent(counter, "add")
        _ = try await add.perform()
        _ = try await add.perform()
        XCTAssertEqual(try connection().document(id: counter.id)?.state["count"], 2)

        _ = try await intent(travel, "toggle").perform()
        XCTAssertEqual(try connection().document(id: travel.id)?.state["passport"], true)
        _ = try await intent(travel, "clear").perform()
        XCTAssertEqual(try connection().document(id: travel.id)?.state["passport"], false)
        do {
            _ = try await intent(family, "run", family: .small).perform()
            XCTFail("A button disabled for the widget family must not execute.")
        } catch {}
        XCTAssertEqual(try connection().document(id: family.id)?.state["count"], 0)
        _ = try await intent(family, "run", family: .large).perform()
        XCTAssertEqual(try connection().document(id: family.id)?.state["count"], 1)
    }

    func testSubwayActionsKeepCoordinatesOnDevice() async throws {
        let program = try loadProgram("subway")
        let network = FixtureNetwork(response: try fixture())
        let result = try await runSubwayRefresh(program, network: network)
        guard let station = result["station"]?.stringValue,
              let lines = result["lines"]?.arrayValue,
              let groups = result["groups"]?.arrayValue,
              let mediumGroups = result["mediumGroups"]?.arrayValue,
              let soon = result["soon"]?.arrayValue,
              let largeColumns = result["largeColumns"]?.arrayValue else {
            return XCTFail("The example action did not return subway state.")
        }
        XCTAssertEqual(program.revision, 6)
        XCTAssertEqual(station, "Kingston-Throop Avs")
        XCTAssertFalse(groups.isEmpty)
        XCTAssertLessThanOrEqual(groups.count, 4)
        XCTAssertLessThanOrEqual(mediumGroups.count, 2)
        XCTAssertLessThanOrEqual(soon.count, 2)
        XCTAssertLessThanOrEqual(largeColumns.count, 2)
        let groupDirections = groups.compactMap { $0["direction"]?.stringValue }
        var largeColumnDirections = [[String]]()
        for value in largeColumns {
            guard let column = value.arrayValue else {
                return XCTFail("The large columns did not contain group lists.")
            }
            XCTAssertLessThanOrEqual(column.count, 2)
            largeColumnDirections.append(column.compactMap { $0["direction"]?.stringValue })
        }
        let expectedColumns = [
            [0, 2].compactMap { groupDirections.indices.contains($0) ? groupDirections[$0] : nil },
            [1, 3].compactMap { groupDirections.indices.contains($0) ? groupDirections[$0] : nil }
        ].filter { !$0.isEmpty }
        XCTAssertEqual(largeColumnDirections, expectedColumns)
        for group in groups {
            guard let direction = group["direction"]?.stringValue, let trains = group["trains"]?.arrayValue else {
                return XCTFail("The groups did not contain directions and train lists.")
            }
            XCTAssertLessThanOrEqual(trains.count, 4)
            for train in trains {
                guard let destination = train["destination"]?.stringValue else {
                    return XCTFail("The trains did not contain destinations.")
                }
                XCTAssertNotEqual(destination, direction)
            }
        }
        let soonTimes = soon.compactMap { $0["at"]?.numberValue }
        XCTAssertEqual(soonTimes, soonTimes.sorted())
        guard let color = lines.first?["color"]?.stringValue,
              let textColor = lines.first?["textColor"]?.stringValue,
              let trainTextColor = groups.first?["trains"]?.arrayValue?.first?["textColor"]?.stringValue else {
            return XCTFail("Route color data was not returned for the layout.")
        }
        XCTAssertFalse(color.isEmpty)
        XCTAssertFalse(textColor.isEmpty)
        XCTAssertFalse(trainTextColor.isEmpty)
        for (index, group) in mediumGroups.enumerated() {
            guard let trains = group["trains"]?.arrayValue else {
                return XCTFail("The medium groups did not contain train lists.")
            }
            XCTAssertLessThanOrEqual(trains.count, 3)
            if index == 1 {
                XCTAssertEqual(group["divider"], true)
            } else {
                XCTAssertNil(group["divider"])
            }
        }
        let urls = await network.requestURLs()
        XCTAssertEqual(urls.count, 1)
        XCTAssertEqual(urls.first?.host(), "realtimerail.nyc")
        XCTAssertEqual(urls.first?.lastPathComponent, "A47")
        XCTAssertFalse(urls.first?.absoluteString.contains("40.6782") == true)
        XCTAssertFalse(urls.first?.absoluteString.contains("-73.9442") == true)
        let encoded = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        XCTAssertFalse(encoded.contains("40.6782"))
        XCTAssertFalse(encoded.contains("-73.9442"))

        let runtime = try WidgetRuntime(program: program, language: .kit())
        let state = try runtime.state(adopting: result)
        for family in WidgetProgram.Family.allCases {
            let tree = try runtime.evaluate(state: state, family: family)
            let trainCount: ([JSONValue]) -> Int = { groups in
                groups.reduce(0) { $0 + ($1["trains"]?.arrayValue?.count ?? 0) }
            }
            let expected = switch family {
            case .small: soon.count
            case .medium: trainCount(mediumGroups)
            case .large: largeColumns.reduce(0) { $0 + trainCount($1.arrayValue ?? []) }
            }
            XCTAssertEqual(tree.arrivalCount, expected, "\(family) arrivals")
            // The "updated" time shows in the header of the medium and large layouts.
            XCTAssertEqual(tree.timeCount, family == .small ? 0 : 1, "\(family) updated time")
        }
    }

    @MainActor
    func testWidgetVisualSnapshots() async throws {
        let snapshots = try XCTUnwrap(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
            .appending(path: "dwk-snapshots", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: snapshots, withIntermediateDirectories: true)
        let databaseURL = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".sqlite")
        let store = try WidgetStore(url: databaseURL, account: "snapshots")
        let defaultSnapshotDate = Date.now

        func loadSnapshotProgram(_ key: String) throws -> WidgetProgram {
            try loadProgram(key, programKey: "snapshot-\(key)-\(UUID().uuidString.lowercased())")
        }

        var digests = [String: String]()
        /// Installs `program` (the same document each time for one program) and saves `state` into it.
        func install(_ program: WidgetProgram, state: WidgetState? = nil) throws -> WidgetDocument {
            let runtime = try WidgetRuntime(program: program, language: .kit())
            let digest = digests[program.programKey] ?? UUID().uuidString
            digests[program.programKey] = digest
            let document = try store.install(program, digest: digest, defaults: runtime.defaults) {
                try runtime.state(adopting: $0)
            }
            guard let state else { return document }
            return try store.save(runtime.state(adopting: state), for: document)
        }

        func render(
            _ document: WidgetDocument,
            family: WidgetFamily,
            width: CGFloat,
            height: CGFloat,
            name: String,
            at date: Date? = nil,
            assertLeadingAtX: Int? = nil
        ) throws {
            let date = date ?? defaultSnapshotDate
            let widget = DynamicWidget(document: document, now: date)
            for (appearance, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
                for (suffix, mode) in [("", WidgetRenderingMode.fullColor), ("-accented", .accented), ("-vibrant", .vibrant)] {
                    let renderer = ImageRenderer(
                        content: DynamicWidgetView(widget: widget, family: family, displaySize: CGSize(width: width, height: height))
                            .executesWidgetActionsInExtension()
                            .environment(\.colorScheme, scheme)
                            .environment(\.widgetRenderingMode, mode)
                            .frame(width: width, height: height, alignment: .topLeading)
                    )
                    renderer.scale = 3
                    let image = try XCTUnwrap(renderer.uiImage)
                    if let assertLeadingAtX, appearance == "light", mode == .fullColor {
                        let cgImage = try XCTUnwrap(image.cgImage)
                        let pixelData = try XCTUnwrap(cgImage.dataProvider?.data)
                        let pixels = try XCTUnwrap(CFDataGetBytePtr(pixelData))
                        let bytesPerPixel = cgImage.bitsPerPixel / 8
                        let firstInkX = (0..<min(180, cgImage.width)).first { x in
                            (50..<min(160, cgImage.height)).contains { y in
                                let offset = y * cgImage.bytesPerRow + x * bytesPerPixel
                                // The small Travel header uses the theme’s muted Caption ink.
                                return pixels[offset] < 160 && pixels[offset + 1] < 160 && pixels[offset + 2] < 160
                            }
                        }
                        XCTAssertNotNil(firstInkX, "Expected dark title pixels in the Travel header")
                        XCTAssertLessThanOrEqual(
                            firstInkX ?? cgImage.width,
                            assertLeadingAtX,
                            "The Travel header should start at the leading margin"
                        )
                    }
                    let data = try XCTUnwrap(image.pngData())
                    let filename = name.replacingOccurrences(of: ".png", with: "-\(appearance)\(suffix)-v6.png")
                    let path = snapshots.appending(path: filename)
                    try data.write(to: path, options: .atomic)
                    print("WIDGET_SNAPSHOT_PATH=\(path.path)")
                }
            }
        }

        let subway = try loadSnapshotProgram("subway")
        let fixtureData = try fixture()
        let feed = try XCTUnwrap(JSONSerialization.jsonObject(with: fixtureData) as? [String: Any])
        let stopTimes = try XCTUnwrap(feed["stopTimes"] as? [[String: Any]])
        let fixtureArrivalTimes = stopTimes.compactMap { stop -> Double? in
            let arrival = (stop["arrival"] as? [String: Any])?["time"] as? String
            let departure = (stop["departure"] as? [String: Any])?["time"] as? String
            return Double(arrival ?? departure ?? "")
        }.filter { $0 > 0 }
        let subwaySnapshotDate = Date(timeIntervalSince1970: try XCTUnwrap(fixtureArrivalTimes.min()) - 120)
        let refreshedState = try await runSubwayRefresh(subway, network: FixtureNetwork(response: fixtureData))
        func richState(from base: WidgetState, at date: Date) throws -> WidgetState {
            let directions = ["Manhattan", "Outbound"]
            let minutes = [16.0, 29.0, 42.0, 57.0]
            let groups: [[String: Any]] = directions.enumerated().map { directionIndex, direction in
                let trains: [[String: Any]] = minutes.enumerated().map { trainIndex, arrival in
                    [
                        "route": "4",
                        "color": "#00933C",
                        "textColor": "#FFFFFF",
                        "destination": directionIndex == 1 && trainIndex == 3
                            ? "Broadway–Lafayette Street" : direction,
                        "at": date.timeIntervalSince1970 + arrival * 60
                    ]
                }
                return ["direction": direction, "trains": trains]
            }
            let mediumGroups: [[String: Any]] = groups.enumerated().map { index, group in
                var mediumGroup: [String: Any] = [
                    "direction": group["direction"] ?? "",
                    "trains": Array((group["trains"] as? [[String: Any]] ?? []).prefix(3))
                ]
                if index == 1 { mediumGroup["divider"] = true }
                return mediumGroup
            }
            let allTrains = groups
                .flatMap { $0["trains"] as? [[String: Any]] ?? [] }
                .sorted { ($0["at"] as? Double ?? 0) < ($1["at"] as? Double ?? 0) }
            var object = try XCTUnwrap(
                JSONSerialization.jsonObject(with: JSONEncoder().encode(base)) as? [String: Any]
            )
            object["station"] = "Nevins St"
            object["lines"] = [["route": "4", "color": "#00933C", "textColor": "#FFFFFF"]]
            object["updated"] = Date.now.timeIntervalSince1970 - 1
            object["vacation"] = false
            object["failed"] = false
            object["groups"] = groups
            object["mediumGroups"] = mediumGroups
            object["soon"] = Array(allTrains.prefix(2))
            object["largeColumns"] = [[groups[0]], [groups[1]]]
            return try JSONDecoder().decode(
                WidgetState.self, from: JSONSerialization.data(withJSONObject: object)
            )
        }
        let richSubwayState = try richState(from: refreshedState, at: subwaySnapshotDate)
        XCTAssertEqual(Set(richSubwayState.keys), Set(subway.files.state.keys))
        let fixtureSubway = try install(subway, state: refreshedState)
        let refreshedSubway = try install(subway, state: richSubwayState)
        let emptySubway = try install(subway, state: subway.files.state)

        // State saved by subway revision 3, whose medium groups had no divider and two trains.
        var revision3State = richSubwayState
        if let mediumGroups = richSubwayState["mediumGroups"]?.arrayValue {
            revision3State["mediumGroups"] = .array(mediumGroups.compactMap { value -> JSONValue? in
                guard let trains = value["trains"]?.arrayValue else { return nil }
                var legacyGroup: [String: JSONValue] = ["trains": .array(Array(trains.prefix(2)))]
                if let direction = value["direction"] { legacyGroup["direction"] = direction }
                return .object(legacyGroup)
            })
        }
        let revision3Subway = try install(subway, state: revision3State)

        let runtime = try WidgetRuntime(program: subway, language: .kit())
        for document in [emptySubway, fixtureSubway, refreshedSubway, revision3Subway] {
            let widget = DynamicWidget(document: document, now: subwaySnapshotDate)
            XCTAssertNil(widget.failure)
            for family in WidgetProgram.Family.allCases {
                let tree = try runtime.evaluate(state: document.state, family: family, now: subwaySnapshotDate)
                let buttons = tree.addressedElements().filter { $0.element.typeName == "IconButton" }
                XCTAssertEqual(buttons.count, 1)
                let button = try XCTUnwrap(buttons.first)
                XCTAssertNotNil(tree.element(at: button.address)?.action(at: [.key("action")]))
            }
        }
        let richMedium = try runtime.evaluate(state: refreshedSubway.state, family: .medium, now: subwaySnapshotDate)
        XCTAssertEqual(richMedium.arrivalCount, 6)
        XCTAssertEqual(richMedium.timeCount, 1)
        XCTAssertEqual(richMedium.dividerCount, 1)
        let revision3Medium = try runtime.evaluate(state: revision3Subway.state, family: .medium, now: subwaySnapshotDate)
        XCTAssertEqual(revision3Medium.dividerCount, 0)

        var vacationState = subway.files.state
        vacationState["vacation"] = true
        let vacationSubway = try install(subway, state: vacationState)

        let sizes: [(WidgetFamily, String, CGFloat, CGFloat)] = [
            (.systemSmall, "small", 158, 158),
            (.systemMedium, "medium", 338, 158),
            (.systemLarge, "large", 338, 354)
        ]
        for (family, name, width, height) in sizes {
            try render(refreshedSubway, family: family, width: width, height: height,
                       name: "subway-brooklyn-\(name).png", at: subwaySnapshotDate)
        }
        try render(revision3Subway, family: .systemMedium, width: 338, height: 158,
                   name: "subway-rev3-state-medium.png", at: subwaySnapshotDate)
        try render(emptySubway, family: .systemMedium, width: 338, height: 158,
                   name: "subway-empty-medium.png")
        try render(vacationSubway, family: .systemMedium, width: 338, height: 158,
                   name: "subway-vacation-medium.png")

        for key in ["travel", "counter"] {
            let document = try install(loadSnapshotProgram(key))
            for (family, name, width, height) in sizes {
                try render(document, family: family, width: width, height: height,
                           name: "\(key)-default-\(name).png",
                           assertLeadingAtX: key == "travel" && family == .systemSmall ? 65 : nil)
            }
        }
    }
}

// MARK: - Helpers

private struct ProgramManifest: Decodable {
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

/// Reads `Examples/Programs/<key>/`, bundled as the test resource folder `Programs`.
private func loadProgram(_ key: String, programKey: String? = nil) throws -> WidgetProgram {
    let directory = try XCTUnwrap(Bundle(for: DemoTests.self).resourceURL).appending(path: "Programs/\(key)")
    let manifest = try JSONDecoder().decode(
        ProgramManifest.self, from: Data(contentsOf: directory.appending(path: "program.json"))
    )
    return WidgetProgram(
        programKey: programKey ?? manifest.programKey, revision: manifest.revision, title: manifest.title,
        summary: manifest.summary, permissions: manifest.permissions, network: manifest.network,
        families: manifest.families, refresh: manifest.refresh,
        kitVersion: manifest.kitVersion,
        files: .init(
            layout: try String(contentsOf: directory.appending(path: "layout.openui"), encoding: .utf8),
            actions: try String(contentsOf: directory.appending(path: "actions.js"), encoding: .utf8),
            state: try JSONDecoder().decode(WidgetState.self, from: Data(contentsOf: directory.appending(path: "state.json")))
        )
    )
}

/// The recorded Transiter response for Kingston-Throop Avs.
private func fixture() throws -> Data {
    try Data(contentsOf: XCTUnwrap(Bundle(for: DemoTests.self).resourceURL).appending(path: "transiter.json"))
}

/// Runs subway's `refresh` with a fixed Brooklyn location and `network` answering `fetch`, through the
/// same `fetch` prelude that `WidgetHost` installs.
private func runSubwayRefresh(_ program: WidgetProgram, network: FixtureNetwork) async throws -> WidgetState {
    let capabilities: [String: ScriptCapability] = [
        "location": { _ in ["latitude": 40.6782, "longitude": -73.9442, "accuracy": 5] },
        ProgramNetwork.capabilityName: { await network.respond(to: $0) }
    ]
    return try await ProgramScript.run("refresh", in: program.files.actions, state: program.files.state,
                                       capabilities: capabilities, prelude: ProgramNetwork.prelude)
}

private func intent(_ document: WidgetDocument, _ statement: String,
                    family: WidgetProgram.Family = .medium) throws -> ExecuteWidgetAction {
    let intent = ExecuteWidgetAction()
    intent.documentID = document.id
    intent.revision = document.program.revision
    let runtime = try WidgetRuntime(program: document.program, language: .kit())
    let now = Date.now
    let root = try runtime.evaluate(state: document.state, family: family, now: now)
    let control = try XCTUnwrap(root.addressedElements().first { $0.element.statementId == statement })
    let press = PressRequest(address: control.address, kind: .action(
        label: statement, plan: [.key("action")], validateForm: true, itemContext: nil, formName: nil))
    intent.press = press.encoded
    intent.now = now.timeIntervalSince1970 * 1_000
    intent.stateDigest = WidgetRuntime.stateDigest(document.state)
    intent.family = family.rawValue
    return intent
}

/// Answers every `fetch` with the fixture and records the requested URLs.
private actor FixtureNetwork {
    private let body: String
    private var urls = [URL]()

    init(response: Data) { body = String(decoding: response, as: UTF8.self) }

    func respond(to request: JSONValue) -> JSONValue {
        if let text = request["url"]?.stringValue, let url = URL(string: text) { urls.append(url) }
        return ["status": 200, "headers": ["content-type": "application/json"], "body": .string(body)]
    }

    func requestURLs() -> [URL] { urls }
}

private extension ElementNode {
    /// Each arrival ends with either "Now" or the minute unit.
    var arrivalCount: Int {
        addressedElements().filter { entry in
            guard case .string(let text)? = entry.element.props["text"]?.kind else { return false }
            return text.string == "Now" || text.string == "m"
        }.count
    }

    var timeCount: Int { addressedElements().filter { $0.element.typeName == "Time" }.count }
    var dividerCount: Int { addressedElements().filter { $0.element.typeName == "Divider" }.count }
}
