import CoreFoundation
import CoreLocation
import Foundation
import OpenUIExecute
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
            if key == "counter" { XCTAssertEqual(manifest.revision, 3) }
            if key == "subway" { XCTAssertEqual(manifest.revision, 5) }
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
            if key == "subway" {
                XCTAssertTrue(try JavaScriptActions.functionNames(script: program.actions).contains("refresh"))
            }
            let runtime: WidgetRuntime
            do {
                runtime = try WidgetRuntime(program: program)
            } catch {
                XCTFail("\(key) program failed validation: \(error)")
                continue
            }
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
        XCTAssertEqual(manifest.revision, 5)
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
        let trains: [[String: Any]] = (0..<16).map { index in
            [
                "route": "A", "color": "#0039A6", "textColor": "#FFFFFF",
                "destination": "Fulton St", "at": Date.now.timeIntervalSince1970 + Double(index * 60)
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
                "trains": Array(groupTrains.prefix(2))
            ]
            if index == 1 { mediumGroup["divider"] = true }
            return mediumGroup
        }
        let largeColumns: [[[String: Any]]] = [[groups[0], groups[2]], [groups[1], groups[3]]].map { column in
            column.map { group in
                var cappedGroup = group
                cappedGroup["trains"] = Array((group["trains"] as? [[String: Any]] ?? []).prefix(2))
                return cappedGroup
            }
        }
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

        let families = ["small", "medium", "large"]
        for family in families {
            let tree = try runtime.render(state: state, family: family)
            var pending = [tree]
            var countdowns = 0
            var dividers = 0
            while let element = pending.popLast() {
                if element.typeName == "Countdown" { countdowns += 1 }
                if element.typeName == "Divider" { dividers += 1 }
                pending.append(contentsOf: element.childElements)
            }
            switch family {
            case "small": XCTAssertEqual(countdowns, 2)
            case "medium": XCTAssertEqual(countdowns, 4)
            case "large": XCTAssertEqual(countdowns, 8)
            default: XCTFail("Unexpected family: \(family)")
            }
            XCTAssertEqual(dividers, family == "medium" ? 1 : 0)
        }
    }

    @MainActor
    func testIntentReplayUsesTheInstalledProgram() async throws {
        let database = try Demo.folder().appending(path: UUID().uuidString + ".sqlite")
        defer { try? FileManager.default.removeItem(at: database) }
        func connection() throws -> WidgetStore { try WidgetStore(url: database, account: "tests") }
        WidgetHost.register { WidgetHost(store: try connection(), displayKind: Demo.display) }
        defer { WidgetHost.register(Demo.host) }

        let counterProgram = WidgetProgram(
            programKey: "counter", revision: 3, title: "Counter", summary: "",
            permissions: [], families: ["small", "medium", "large"],
            layout: """
                $count = 0
                add = Button("Add one", @Set($count, $count + 1))
                root = Widget([Metric("Count", $count), add])
                """,
            actions: "", initialState: ["count": .number(0)]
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
        XCTAssertEqual(try connection().document(id: counter.id)?.state["count"], .number(0))
        _ = try await ExecuteWidgetAction(
            documentKey: counter.id, revision: 3, actionKey: "add"
        ).perform()
        XCTAssertEqual(try connection().document(id: counter.id)?.state["count"], .number(1))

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
              case .array(let soon)? = state["soon"],
              case .array(let largeColumns)? = state["largeColumns"] else {
            return XCTFail("The example action did not return subway state.")
        }
        let actionManifest = try JSONDecoder().decode(
            ProgramManifest.self,
            from: Data(contentsOf: directory.appending(path: "program.json"))
        )
        XCTAssertEqual(actionManifest.revision, 5)
        XCTAssertEqual(station, "Kingston-Throop Avs")
        XCTAssertFalse(groups.isEmpty)
        XCTAssertLessThanOrEqual(groups.count, 4)
        XCTAssertLessThanOrEqual(mediumGroups.count, 2)
        XCTAssertLessThanOrEqual(soon.count, 2)
        XCTAssertLessThanOrEqual(largeColumns.count, 2)
        let groupDirections = groups.compactMap { value -> String? in
            guard case .object(let group) = value,
                  case .string(let direction)? = group["direction"] else { return nil }
            return direction
        }
        let aDestinations = groups.flatMap { value -> [String] in
            guard case .object(let group) = value,
                  case .array(let trains)? = group["trains"] else { return [] }
            return trains.compactMap { value in
                guard case .object(let train) = value,
                      case .string(let route)? = train["route"],
                      route == "A",
                      case .string(let destination)? = train["destination"] else { return nil }
                return destination
            }
        }
        XCTAssertEqual(Set(aDestinations), Set(["Far Rockaway-Mott Av", "Lefferts Blvd"]))
        var largeColumnDirections = [[String]]()
        for value in largeColumns {
            guard case .array(let column) = value else {
                return XCTFail("The large columns did not contain group lists.")
            }
            XCTAssertLessThanOrEqual(column.count, 2)
            for groupValue in column {
                guard case .object(let group) = groupValue,
                      case .string(let direction)? = group["direction"],
                      case .array(let trains)? = group["trains"] else {
                    return XCTFail("The large groups did not contain train lists.")
                }
                guard let sourceValue = groups.first(where: { value in
                    guard case .object(let source) = value,
                          case .string(let sourceDirection)? = source["direction"] else { return false }
                    return sourceDirection == direction
                }),
                case .object(let source) = sourceValue,
                case .array(let sourceTrains)? = source["trains"] else {
                    return XCTFail("The large group was missing from the source groups.")
                }
                XCTAssertEqual(trains.count, column.count == 2 ? min(sourceTrains.count, 2) : sourceTrains.count)
            }
            largeColumnDirections.append(column.compactMap { value in
                guard case .object(let group) = value,
                      case .string(let direction)? = group["direction"] else { return nil }
                return direction
            })
        }
        let expectedColumns = [
            [0, 2].compactMap { groupDirections.indices.contains($0) ? groupDirections[$0] : nil },
            [1, 3].compactMap { groupDirections.indices.contains($0) ? groupDirections[$0] : nil }
        ].filter { !$0.isEmpty }
        XCTAssertEqual(largeColumnDirections, expectedColumns)
        for value in groups {
            guard case .object(let group) = value,
                  case .string(let direction)? = group["direction"],
                  case .array(let trains)? = group["trains"] else {
                return XCTFail("The groups did not contain directions and train lists.")
            }
            XCTAssertFalse(direction.isEmpty)
            for trainValue in trains {
                guard case .object(let train) = trainValue,
                      case .string(let destination)? = train["destination"] else {
                    return XCTFail("The trains did not contain destinations.")
                }
                XCTAssertFalse(destination.isEmpty)
            }
        }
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
        for (index, groupValue) in mediumGroups.enumerated() {
            guard case .object(let group) = groupValue,
                  case .array(let trains)? = group["trains"] else {
                return XCTFail("The medium groups did not contain train lists.")
            }
            XCTAssertLessThanOrEqual(trains.count, 2)
            if index == 1 {
                XCTAssertEqual(group["divider"], .bool(true))
            } else {
                XCTAssertNil(group["divider"])
            }
        }
        for groupValue in groups {
            guard case .object(let group) = groupValue,
                  case .array(let trains)? = group["trains"] else {
                return XCTFail("The groups did not contain train lists.")
            }
            XCTAssertLessThanOrEqual(trains.count, 4)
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
            let expectedCount: Int
            switch family {
            case "small":
                expectedCount = soon.count
            case "medium":
                expectedCount = mediumGroups.reduce(0) { count, value in
                    guard case .object(let group) = value,
                          case .array(let trains)? = group["trains"] else { return count }
                    return count + trains.count
                }
            case "large":
                expectedCount = largeColumns.reduce(0) { count, value in
                    guard case .array(let column) = value else { return count }
                    return count + column.reduce(0) { groupCount, value in
                        guard case .object(let group) = value,
                              case .array(let trains)? = group["trains"] else { return groupCount }
                        return groupCount + trains.count
                    }
                }
            default:
                XCTFail("Unexpected family: \(family)")
                continue
            }
            XCTAssertEqual(countdowns, expectedCount)
        }
    }

    @MainActor
    func testWidgetVisualSnapshots() async throws {
        let resources = try XCTUnwrap(Bundle(for: DemoTests.self).resourceURL)
        let programsDirectory = resources.appending(path: "Programs")
        let snapshots = try XCTUnwrap(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
            .appending(path: "dwk-snapshots", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: snapshots, withIntermediateDirectories: true)
        let databaseURL = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".sqlite")
        let store = try WidgetStore(url: databaseURL, account: "snapshots")
        let defaultSnapshotDate = Date.now

        func loadProgram(_ key: String) throws -> WidgetProgram {
            let directory = programsDirectory.appending(path: key)
            let manifest = try JSONDecoder().decode(
                ProgramManifest.self,
                from: Data(contentsOf: directory.appending(path: "program.json"))
            )
            return WidgetProgram(
                programKey: "snapshot-\(key)-\(UUID().uuidString.lowercased())",
                revision: manifest.revision, title: manifest.title, summary: manifest.summary,
                permissions: manifest.permissions, network: manifest.network, families: manifest.families,
                refresh: manifest.refresh, libraryVersion: manifest.libraryVersion,
                languageVersion: manifest.languageVersion,
                layout: try String(contentsOf: directory.appending(path: "layout.openui"), encoding: .utf8),
                actions: try String(contentsOf: directory.appending(path: "actions.js"), encoding: .utf8),
                initialState: try JSONDecoder().decode(
                    WidgetState.self, from: Data(contentsOf: directory.appending(path: "state.json"))
                )
            )
        }

        var digests = [String: String]()
        func install(_ program: WidgetProgram, state: WidgetState? = nil) throws -> WidgetDocument {
            let runtime = try WidgetRuntime(program: program)
            let digest = digests[program.programKey] ?? UUID().uuidString
            digests[program.programKey] = digest
            let document = try store.install(
                program: program, digest: digest, defaults: runtime.defaults
            )
            guard let state else { return document }
            return try store.mutate(id: document.id, revision: program.revision) { _ in state }
        }

        func render(
            _ document: WidgetDocument,
            family: WidgetFamily,
            width: CGFloat,
            height: CGFloat,
            name: String,
            at date: Date? = nil,
            version: Int = 5,
            assertLeadingAtX: Int? = nil
        ) throws {
            let date = date ?? defaultSnapshotDate
            let widget = DynamicWidget(document: document, now: date)
            for (appearance, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
                let renderer = ImageRenderer(
                    content: DynamicWidgetView(widget: widget, date: date, family: family)
                        .environment(\.colorScheme, scheme)
                        .frame(width: width, height: height, alignment: .topLeading)
                )
                renderer.scale = 3
                let image = try XCTUnwrap(renderer.uiImage)
                if let assertLeadingAtX, appearance == "light" {
                    let cgImage = try XCTUnwrap(image.cgImage)
                    let pixelData = try XCTUnwrap(cgImage.dataProvider?.data)
                    let pixels = try XCTUnwrap(CFDataGetBytePtr(pixelData))
                    let bytesPerPixel = cgImage.bitsPerPixel / 8
                    let firstInkX = (0..<min(180, cgImage.width)).first { x in
                        (50..<min(160, cgImage.height)).contains { y in
                            let offset = y * cgImage.bytesPerRow + x * bytesPerPixel
                            return pixels[offset] < 96 && pixels[offset + 1] < 96 && pixels[offset + 2] < 96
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
                let filename = name.replacingOccurrences(of: ".png", with: "-\(appearance)-v\(version).png")
                let path = snapshots.appending(path: filename)
                try data.write(to: path, options: .atomic)
                print("WIDGET_SNAPSHOT_PATH=\(path.path)")
            }
        }

        let subway = try loadProgram("subway")
        let fixture = try Data(contentsOf: resources.appending(path: "transiter.json"))
        let feed = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        let stopTimes = try XCTUnwrap(feed["stopTimes"] as? [[String: Any]])
        let fixtureArrivalTimes = stopTimes.compactMap { stop -> Double? in
            let arrival = (stop["arrival"] as? [String: Any])?["time"] as? String
            let departure = (stop["departure"] as? [String: Any])?["time"] as? String
            return Double(arrival ?? departure ?? "")
        }.filter { $0 > 0 }
        let subwaySnapshotDate = Date(timeIntervalSince1970: try XCTUnwrap(fixtureArrivalTimes.min()) - 120)
        let refreshResult = try await JavaScriptActions.run(
            script: subway.actions, function: "refresh", state: .object([:]),
            host: SubwayFixtureHost(response: fixture)
        )
        let refreshedState = try JSONDecoder().decode(WidgetState.self, from: refreshResult.encoded())
        func richState(
            from base: WidgetState,
            directions: [String] = ["Manhattan local via Central Park", "Brooklyn"],
            longDestinationIndex: Int = 1,
            at date: Date
        ) throws -> WidgetState {
            let minutes = [16.0, 29.0, 42.0, 57.0]
            let groups: [[String: Any]] = directions.enumerated().map { directionIndex, direction in
                let trains: [[String: Any]] = minutes.enumerated().map { trainIndex, arrival in
                    let route = directionIndex == 0 ? "A" : "4"
                    let color = route == "A" ? "#0039A6" : "#00933C"
                    let destination: String
                    if directionIndex == 0 {
                        switch trainIndex {
                        case 0: destination = "Far Rockaway–Mott Av"
                        case 1: destination = "Lefferts Blvd"
                        case 2: destination = "Inwood–207 St"
                        default: destination = "168 St"
                        }
                    } else if directionIndex == directions.count - 1 && trainIndex == longDestinationIndex {
                        destination = "Broadway–Lafayette Street"
                    } else {
                        destination = direction
                    }
                    return [
                        "route": route,
                        "color": color,
                        "textColor": "#FFFFFF",
                        "destination": destination,
                        "at": date.timeIntervalSince1970 + arrival * 60
                    ]
                }
                return ["direction": direction, "trains": trains]
            }
            let mediumGroups: [[String: Any]] = groups.prefix(2).enumerated().map { index, group in
                var mediumGroup: [String: Any] = [
                    "direction": group["direction"] ?? "",
                    "trains": Array((group["trains"] as? [[String: Any]] ?? []).prefix(2))
                ]
                if index == 1 { mediumGroup["divider"] = true }
                return mediumGroup
            }
            let largeColumns: [[[String: Any]]] = [
                [0, 2].compactMap { groups.indices.contains($0) ? groups[$0] : nil },
                [1, 3].compactMap { groups.indices.contains($0) ? groups[$0] : nil }
            ].filter { !$0.isEmpty }.map { column in
                guard column.count == 2 else { return column }
                return column.map { group in
                    var largeGroup = group
                    largeGroup["trains"] = Array((group["trains"] as? [[String: Any]] ?? []).prefix(2))
                    return largeGroup
                }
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
            object["largeColumns"] = largeColumns
            return try JSONDecoder().decode(
                WidgetState.self, from: JSONSerialization.data(withJSONObject: object)
            )
        }
        let richSubwayState = try richState(from: refreshedState, at: subwaySnapshotDate)
        let fourDirectionState = try richState(
            from: refreshedState,
            directions: ["Manhattan", "Outbound", "Brooklyn", "Queens"],
            longDestinationIndex: 1,
            at: subwaySnapshotDate
        )
        XCTAssertEqual(Set(richSubwayState.keys), Set(subway.initialState.keys))
        XCTAssertEqual(Set(fourDirectionState.keys), Set(subway.initialState.keys))
        guard case .array(let twoDirectionColumns)? = richSubwayState["largeColumns"] else {
            return XCTFail("The two-direction snapshot fixture was incomplete.")
        }
        XCTAssertEqual(twoDirectionColumns.count, 2)
        for value in twoDirectionColumns {
            guard case .array(let column) = value,
                  case .object(let group)? = column.first,
                  case .array(let trains)? = group["trains"] else {
                return XCTFail("The two-direction large fixture did not contain train lists.")
            }
            XCTAssertEqual(column.count, 1)
            XCTAssertEqual(trains.count, 4)
        }
        let fixtureSubway = try install(subway, state: refreshedState)
        let refreshedSubway = try install(subway, state: richSubwayState)
        let fourDirectionSubway = try install(subway, state: fourDirectionState)
        let emptySubway = try install(subway, state: subway.initialState)

        var revision3State = richSubwayState
        if case .array(let mediumGroups)? = richSubwayState["mediumGroups"] {
            let legacyGroups: [DynamicWidgetKit.JSON] = mediumGroups.compactMap { value -> DynamicWidgetKit.JSON? in
                guard case .object(let group) = value,
                      case .array(let trains)? = group["trains"] else { return nil }
                var legacyGroup: [String: DynamicWidgetKit.JSON] = [:]
                if let direction = group["direction"] { legacyGroup["direction"] = direction }
                var legacyTrains = Array(trains.prefix(2))
                if !legacyTrains.isEmpty, case .object(var train) = legacyTrains[0] {
                    train["destination"] = .string("")
                    legacyTrains[0] = .object(train)
                }
                legacyGroup["trains"] = .array(legacyTrains)
                return .object(legacyGroup)
            }
            revision3State["mediumGroups"] = .array(legacyGroups)
        }
        let revision3Subway = try install(subway, state: revision3State)

        func assertRefreshButtonIDs(_ document: WidgetDocument, stateName: String) {
            let widget = DynamicWidget(document: document, now: defaultSnapshotDate)
            XCTAssertNil(widget.failureReason, "\(stateName) Subway failed to render")
            for family in ["small", "medium", "large"] {
                guard let tree = widget.trees[family] else {
                    XCTFail("\(stateName) Subway has no \(family) render")
                    continue
                }
                var pending = [tree]
                var buttons = [tree].filter { $0.typeName == "Button" }
                while let element = pending.popLast() {
                    let children = element.childElements
                    buttons.append(contentsOf: children.filter { $0.typeName == "Button" })
                    pending.append(contentsOf: children)
                }
                XCTAssertEqual(buttons.count, 1, "\(stateName) Subway \(family) should have one refresh button")
                for button in buttons {
                    XCTAssertNotNil(button.statementId, "\(stateName) Subway \(family) button needs a statementId")
                }
            }
        }
        assertRefreshButtonIDs(emptySubway, stateName: "Empty")
        assertRefreshButtonIDs(fixtureSubway, stateName: "Transiter fixture")
        assertRefreshButtonIDs(refreshedSubway, stateName: "Rich fixture")
        assertRefreshButtonIDs(fourDirectionSubway, stateName: "Four-direction fixture")
        assertRefreshButtonIDs(revision3Subway, stateName: "Revision 3 saved state")
        let richWidget = DynamicWidget(document: refreshedSubway, now: subwaySnapshotDate)
        XCTAssertNil(richWidget.failureReason)
        let richMedium = try XCTUnwrap(richWidget.trees["medium"])
        var richElements = [richMedium]
        var richCountdownCount = 0
        var richDividerCount = 0
        while let element = richElements.popLast() {
            if element.typeName == "Countdown" { richCountdownCount += 1 }
            if element.typeName == "Divider" { richDividerCount += 1 }
            richElements.append(contentsOf: element.childElements)
        }
        XCTAssertEqual(richCountdownCount, 4)
        XCTAssertEqual(richDividerCount, 1)
        let fourDirectionWidget = DynamicWidget(document: fourDirectionSubway, now: subwaySnapshotDate)
        XCTAssertNil(fourDirectionWidget.failureReason)
        guard case .array(let fourDirectionGroups)? = fourDirectionState["groups"],
              case .array(let fourDirectionColumns)? = fourDirectionState["largeColumns"] else {
            return XCTFail("The four-direction snapshot fixture was incomplete.")
        }
        XCTAssertEqual(fourDirectionGroups.count, 4)
        XCTAssertEqual(fourDirectionColumns.count, 2)
        for value in fourDirectionGroups {
            guard case .object(let group) = value,
                  case .array(let trains)? = group["trains"] else {
                return XCTFail("The four-direction snapshot fixture did not contain train lists.")
            }
            XCTAssertEqual(trains.count, 4)
        }
        for value in fourDirectionColumns {
            guard case .array(let column) = value else {
                return XCTFail("The four-direction large fixture did not contain group lists.")
            }
            XCTAssertEqual(column.count, 2)
            for value in column {
                guard case .object(let group) = value,
                      case .array(let trains)? = group["trains"] else {
                    return XCTFail("The four-direction large fixture did not contain train lists.")
                }
                XCTAssertEqual(trains.count, 2)
            }
        }
        let revision3Widget = DynamicWidget(document: revision3Subway, now: subwaySnapshotDate)
        XCTAssertNil(revision3Widget.failureReason)
        let revision3Medium = try XCTUnwrap(revision3Widget.trees["medium"])
        var revision3Elements = [revision3Medium]
        var revision3DividerCount = 0
        while let element = revision3Elements.popLast() {
            if element.typeName == "Divider" { revision3DividerCount += 1 }
            revision3Elements.append(contentsOf: element.childElements)
        }
        XCTAssertEqual(revision3DividerCount, 0)

        var vacationState = subway.initialState
        vacationState["vacation"] = .bool(true)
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
        try render(refreshedSubway, family: .systemMedium, width: 338, height: 158,
                   name: "subway-brooklyn-medium.png", at: subwaySnapshotDate, version: 7)
        try render(refreshedSubway, family: .systemLarge, width: 338, height: 354,
                   name: "subway-brooklyn-large.png", at: subwaySnapshotDate, version: 7)
        try render(fourDirectionSubway, family: .systemLarge, width: 338, height: 354,
                   name: "subway-four-directions-large.png", at: subwaySnapshotDate, version: 7)
        try render(revision3Subway, family: .systemMedium, width: 338, height: 158,
                   name: "subway-rev3-state-medium.png", at: subwaySnapshotDate)
        try render(emptySubway, family: .systemMedium, width: 338, height: 158,
                   name: "subway-empty-medium.png")
        try render(vacationSubway, family: .systemMedium, width: 338, height: 158,
                   name: "subway-vacation-medium.png")

        for key in ["travel", "counter"] {
            let document = try install(loadProgram(key))
            for (family, name, width, height) in sizes {
                try render(document, family: family, width: width, height: height,
                           name: "\(key)-default-\(name).png",
                           assertLeadingAtX: key == "travel" && family == .systemSmall ? 65 : nil)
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
