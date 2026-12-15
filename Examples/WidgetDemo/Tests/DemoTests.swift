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
        XCTAssertTrue(program.layout.contains("mediumBody = Stack(mediumRows, \"horizontal\", 0, \"leading\")"))
        XCTAssertTrue(program.layout.contains("largeBody = Stack(largeGroupViews, \"horizontal\", 4, \"leading\")"))
        XCTAssertEqual(
            program.layout.components(separatedBy: "], \"horizontal\", 4, \"leading\"))").count - 1,
            2
        )
        XCTAssertTrue(program.layout.contains("Spacer()\n    ], \"vertical\", 8, \"trailing\")"))
        let largeGroupLayout = program.layout.components(separatedBy: "largeGroupViews = @Each").last?
            .components(separatedBy: "\nheader =").first ?? ""
        XCTAssertFalse(largeGroupLayout.isEmpty)
        XCTAssertFalse(largeGroupLayout.contains("group.divider ? Divider() : null"))
        let runtime = try WidgetRuntime(program: program)
        let trains: [[String: Any]] = (0..<16).map { index in
            [
                "route": index.isMultiple(of: 2) ? "A" : "C", "color": "#0039A6", "textColor": "#FFFFFF",
                "destination": "Fulton St", "at": Date.now.timeIntervalSince1970 + Double(index * 60)
            ]
        }
        let groups: [[String: Any]] = (0..<2).map { index in
            [
                "directionId": index == 0 ? false : true,
                "direction": index == 0 ? "Manhattan" : "Brooklyn",
                "trains": Array(trains[(index * 6)..<(index * 6 + 6)])
            ]
        }
        let mediumGroups: [[String: Any]] = groups.prefix(2).enumerated().map { index, group in
            let groupTrains = group["trains"] as? [[String: Any]] ?? []
            let displayTrains = groupTrains.map { train -> [String: Any] in
                var mediumTrain = train
                mediumTrain["label"] = "Fulton"
                return mediumTrain
            }
            var mediumGroup: [String: Any] = [
                "direction": group["direction"] ?? "",
                "heading": group["direction"] ?? "",
                "trains": Array(displayTrains.prefix(2)),
                "largeTrains": displayTrains
            ]
            if index == 1 { mediumGroup["divider"] = true }
            return mediumGroup
        }
        let largeColumns: [[[String: Any]]] = groups.map { [$0] }
        let stateData = try JSONSerialization.data(withJSONObject: [
            "station": "Nostrand Av",
            "lines": [["route": "A", "color": "#0039A6", "textColor": "#FFFFFF"], ["route": "C", "color": "#0039A6", "textColor": "#FFFFFF"]],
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
            case "large": XCTAssertEqual(countdowns, 12)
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
        XCTAssertEqual(station, "Nostrand Av")
        XCTAssertFalse(groups.isEmpty)
        XCTAssertEqual(groups.count, 2)
        XCTAssertLessThanOrEqual(mediumGroups.count, 2)
        XCTAssertLessThanOrEqual(soon.count, 2)
        XCTAssertLessThanOrEqual(largeColumns.count, 2)
        let groupDirections = groups.compactMap { value -> String? in
            guard case .object(let group) = value,
                  case .string(let direction)? = group["direction"] else { return nil }
            return direction
        }
        XCTAssertEqual(groupDirections, ["Manhattan local via Central Park", "Brooklyn - Rockaway Express"])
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
        XCTAssertEqual(Set(aDestinations), Set(["168 St", "Inwood-207 St", "Far Rockaway-Mott Av", "Lefferts Blvd"]))
        var groupDirectionIDs = [Bool]()
        for groupValue in groups {
            guard case .object(let group) = groupValue,
                  case .bool(let directionId)? = group["directionId"],
                  case .array(let trains)? = group["trains"] else {
                return XCTFail("The groups did not contain direction IDs and trains.")
            }
            groupDirectionIDs.append(directionId)
            XCTAssertEqual(Set(trains.compactMap { value -> String? in
                guard case .object(let train) = value,
                      case .string(let route)? = train["route"] else { return nil }
                return route
            }), Set(["A", "C"]))
            let times = trains.compactMap { value -> Double? in
                guard case .object(let train) = value,
                      case .number(let at)? = train["at"] else { return nil }
                return at
            }
            XCTAssertEqual(times, times.sorted())
        }
        XCTAssertEqual(groupDirectionIDs, [false, true])
        var largeColumnDirections = [[String]]()
        for value in largeColumns {
            guard case .array(let column) = value else {
                return XCTFail("The large columns did not contain group lists.")
            }
            XCTAssertEqual(column.count, 1)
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
                XCTAssertEqual(trains.count, min(sourceTrains.count, 6))
            }
            largeColumnDirections.append(column.compactMap { value in
                guard case .object(let group) = value,
                      case .string(let direction)? = group["direction"] else { return nil }
                return direction
            })
        }
        XCTAssertEqual(largeColumnDirections, groupDirections.map { [$0] })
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
        var largeALabels = [String]()
        var allLargeLabels = [String]()
        for (index, groupValue) in mediumGroups.enumerated() {
            guard case .object(let group) = groupValue,
                  case .string(let heading)? = group["heading"],
                  case .array(let trains)? = group["trains"],
                  case .array(let largeTrains)? = group["largeTrains"] else {
                return XCTFail("The medium groups did not contain display fields and train lists.")
            }
            XCTAssertEqual(heading, index == 0 ? "Manhattan" : "Brooklyn")
            XCTAssertLessThanOrEqual(trains.count, 2)
            XCTAssertEqual(largeTrains.count, 6)
            let labels = trains.compactMap { value -> String? in
                guard case .object(let train) = value,
                      case .string(let label)? = train["label"] else { return nil }
                return label
            }
            XCTAssertEqual(labels, index == 0 ? ["168 St", "168 St"] : ["Far Rockaway", "Broadway"])
            let largeTrainLabels = largeTrains.compactMap { value -> String? in
                guard case .object(let train) = value,
                      case .string(let label)? = train["label"] else { return nil }
                return label
            }
            allLargeLabels.append(contentsOf: largeTrainLabels)
            largeALabels.append(contentsOf: largeTrains.compactMap { value -> String? in
                guard case .object(let train) = value,
                      case .string("A")? = train["route"],
                      case .string(let label)? = train["label"] else { return nil }
                return label
            })
            if index == 1 {
                XCTAssertEqual(group["divider"], .bool(true))
            } else {
                XCTAssertNil(group["divider"])
            }
        }
        XCTAssertEqual(Set(largeALabels), Set(["168 St", "Inwood", "Far Rockaway", "Lefferts"]))
        XCTAssertTrue(Set(allLargeLabels).contains("Euclid"))
        for groupValue in groups {
            guard case .object(let group) = groupValue,
                  case .array(let trains)? = group["trains"] else {
                return XCTFail("The groups did not contain train lists.")
            }
            XCTAssertLessThanOrEqual(trains.count, 6)
        }
        let urls = await host.requestURLs()
        XCTAssertEqual(urls.count, 1)
        XCTAssertEqual(urls.first?.host, "realtimerail.nyc")
        XCTAssertEqual(urls.first?.lastPathComponent, "A46")
        XCTAssertFalse(urls.first?.absoluteString.contains("40.680438") == true)
        XCTAssertFalse(urls.first?.absoluteString.contains("-73.950426") == true)
        let encoded = String(decoding: try result.encoded(), as: UTF8.self)
        XCTAssertFalse(encoded.contains("40.680438"))
        XCTAssertFalse(encoded.contains("-73.950426"))

        var noHeadsignFeed = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        var noHeadsignStopTimes = try XCTUnwrap(noHeadsignFeed["stopTimes"] as? [[String: Any]])
        for index in noHeadsignStopTimes.indices {
            noHeadsignStopTimes[index].removeValue(forKey: "headsign")
        }
        noHeadsignFeed["stopTimes"] = noHeadsignStopTimes
        let noHeadsignResponse = try JSONSerialization.data(withJSONObject: noHeadsignFeed)
        let noHeadsignResult = try await JavaScriptActions.run(
            script: script,
            function: "refresh",
            state: OpenUIExecute.JSON.object([:]),
            host: SubwayFixtureHost(response: noHeadsignResponse)
        )
        guard case .object(let noHeadsignState) = noHeadsignResult,
              case .array(let noHeadsignGroups)? = noHeadsignState["groups"] else {
            return XCTFail("The action did not return groups without headsigns.")
        }
        let fallbackDirections = noHeadsignGroups.compactMap { value -> String? in
            guard case .object(let group) = value,
                  case .string(let direction)? = group["direction"] else { return nil }
            return direction
        }
        XCTAssertEqual(fallbackDirections, ["Uptown", "Downtown"])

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
            directions: [String] = ["Manhattan local via Central Park", "Brooklyn - Rockaway Express"],
            longDestinationIndex: Int = 1,
            at date: Date
        ) throws -> WidgetState {
            let minutes = [16.0, 29.0, 42.0, 57.0, 70.0, 83.0]
            let groups: [[String: Any]] = directions.enumerated().map { directionIndex, direction in
                let trains: [[String: Any]] = minutes.enumerated().map { trainIndex, arrival in
                    let route = trainIndex.isMultiple(of: 2) ? "A" : "C"
                    let color = "#0039A6"
                    let destinations = directionIndex == 0
                        ? ["Far Rockaway–Mott Av", "Inwood–207 St", "Lefferts Blvd", "Broadway–Lafayette Street", "Inwood–207 St", "168 St"]
                        : ["Far Rockaway–Mott Av", "Broadway–Lafayette Street", "Lefferts Blvd", "Euclid Av", "Far Rockaway–Mott Av", "Euclid Av"]
                    let destination = trainIndex == longDestinationIndex && directionIndex == directions.count - 1
                        ? "Broadway–Lafayette Street"
                        : destinations[trainIndex]
                    return [
                        "route": route,
                        "color": color,
                        "textColor": "#FFFFFF",
                        "destination": destination,
                        "at": date.timeIntervalSince1970 + arrival * 60
                    ]
                }
                return ["directionId": directionIndex == 0 ? false : true, "direction": direction, "trains": trains]
            }
            func cutText(_ value: String, separators: [String]) -> String {
                let end = separators.compactMap { value.range(of: $0)?.lowerBound }.min(by: <) ?? value.endIndex
                let shortened = String(value[..<end]).trimmingCharacters(in: .whitespaces)
                return shortened.isEmpty ? value : shortened
            }
            func capText(_ value: String, limit: Int) -> String {
                guard value.count > limit else { return value }
                return String(value.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
            }
            func shortDestination(_ value: String) -> String {
                var destination = cutText(value, separators: ["-", "–", " via ", " & "])
                if let suffix = destination.range(of: #" (?:Blvd|Avs?|Sts?)$"#, options: .regularExpression) {
                    let withoutSuffix = String(destination[..<suffix.lowerBound]).trimmingCharacters(in: .whitespaces)
                    if withoutSuffix.count >= 4, Int(withoutSuffix) == nil {
                        destination = withoutSuffix
                    }
                }
                return capText(destination, limit: 12)
            }
            func shortHeading(_ value: String) -> String {
                capText(
                    cutText(value, separators: [" local", " via ", " express", " & ", " - "]),
                    limit: 18
                )
            }
            let mediumGroups: [[String: Any]] = groups.prefix(2).enumerated().map { index, group in
                let direction = group["direction"] as? String ?? ""
                let groupTrains = group["trains"] as? [[String: Any]] ?? []
                let displayTrains = groupTrains.map { train -> [String: Any] in
                    var mediumTrain = train
                    let destination = train["destination"] as? String ?? ""
                    mediumTrain["label"] = shortDestination(destination)
                    return mediumTrain
                }
                var mediumGroup: [String: Any] = [
                    "direction": direction,
                    "heading": shortHeading(direction),
                    "trains": Array(displayTrains.prefix(2)),
                    "largeTrains": displayTrains
                ]
                if index == 1 { mediumGroup["divider"] = true }
                return mediumGroup
            }
            let largeColumns: [[[String: Any]]] = groups.map { [$0] }
            let allTrains = groups
                .flatMap { $0["trains"] as? [[String: Any]] ?? [] }
                .sorted { ($0["at"] as? Double ?? 0) < ($1["at"] as? Double ?? 0) }
            var object = try XCTUnwrap(
                JSONSerialization.jsonObject(with: JSONEncoder().encode(base)) as? [String: Any]
            )
            object["station"] = "Nostrand Av"
            object["lines"] = [["route": "A", "color": "#0039A6", "textColor": "#FFFFFF"], ["route": "C", "color": "#0039A6", "textColor": "#FFFFFF"]]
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
        let longHeadingState = try richState(
            from: refreshedState,
            directions: ["Northern Manhattan express", "Brooklyn - Rockaway Express"],
            longDestinationIndex: 1,
            at: subwaySnapshotDate
        )
        XCTAssertEqual(Set(richSubwayState.keys), Set(subway.initialState.keys))
        XCTAssertEqual(Set(longHeadingState.keys), Set(subway.initialState.keys))
        guard case .array(let longHeadingGroups)? = longHeadingState["mediumGroups"] else {
            return XCTFail("The long-heading fixture did not contain medium groups.")
        }
        let longHeadings = longHeadingGroups.compactMap { value -> String? in
            guard case .object(let group) = value,
                  case .string(let heading)? = group["heading"] else { return nil }
            return heading
        }
        XCTAssertEqual(longHeadings, ["Northern Manhattan", "Brooklyn"])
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
            XCTAssertEqual(trains.count, 6)
        }
        let fixtureSubway = try install(subway, state: refreshedState)
        let refreshedSubway = try install(subway, state: richSubwayState)
        let longHeadingSubway = try install(subway, state: longHeadingState)
        let emptySubway = try install(subway, state: subway.initialState)

        var revision3State = richSubwayState
        if case .array(let mediumGroups)? = richSubwayState["mediumGroups"] {
            let legacyGroups: [DynamicWidgetKit.JSON] = mediumGroups.compactMap { value -> DynamicWidgetKit.JSON? in
                guard case .object(let group) = value,
                      case .array(let trains)? = group["trains"] else { return nil }
                var legacyGroup: [String: DynamicWidgetKit.JSON] = [:]
                if let direction = group["direction"] { legacyGroup["direction"] = direction }
                var legacyTrains = Array(trains.prefix(2))
                for index in legacyTrains.indices {
                    guard case .object(var train) = legacyTrains[index] else { continue }
                    train["label"] = nil
                    if index == 0 { train["destination"] = .string("") }
                    legacyTrains[index] = .object(train)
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
        assertRefreshButtonIDs(longHeadingSubway, stateName: "Long-heading fixture")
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
        let richLarge = try XCTUnwrap(richWidget.trees["large"])
        var richLargeElements = [richLarge]
        var richLargeCountdownCount = 0
        var richLargeDividerCount = 0
        while let element = richLargeElements.popLast() {
            if element.typeName == "Countdown" { richLargeCountdownCount += 1 }
            if element.typeName == "Divider" { richLargeDividerCount += 1 }
            richLargeElements.append(contentsOf: element.childElements)
        }
        XCTAssertEqual(richLargeCountdownCount, 12)
        XCTAssertEqual(richLargeDividerCount, 0)
        let longHeadingWidget = DynamicWidget(document: longHeadingSubway, now: subwaySnapshotDate)
        XCTAssertNil(longHeadingWidget.failureReason)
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
                   name: "subway-brooklyn-medium.png", at: subwaySnapshotDate, version: 14)
        try render(refreshedSubway, family: .systemLarge, width: 338, height: 354,
                   name: "subway-brooklyn-large.png", at: subwaySnapshotDate, version: 14)
        try render(longHeadingSubway, family: .systemMedium, width: 338, height: 158,
                   name: "subway-long-heading-medium.png", at: subwaySnapshotDate, version: 9)
        try render(revision3Subway, family: .systemMedium, width: 338, height: 158,
                   name: "subway-rev3-state-medium.png", at: subwaySnapshotDate, version: 9)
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
        ExecuteCoordinate(latitude: 40.680438, longitude: -73.950426, accuracy: 5)
    }

    func requestURLs() -> [URL] { urls }
}
