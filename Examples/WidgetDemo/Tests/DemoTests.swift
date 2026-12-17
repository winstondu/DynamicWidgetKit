import AppIntents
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
    @MainActor
    func testWidgetTextDoesNotInstallUIKitTextInputs() throws {
        let program = try loadProgram("counter")
        let document = WidgetDocument(id: "counter", title: program.title, program: program,
                                      state: ["count": 3], stateVersion: 1, updatedAt: .now)
        let widget = DynamicWidget(document: document)
        XCTAssertNil(widget.failure)
        let view = DynamicWidgetView(widget: widget, family: .systemSmall)
            .executesWidgetActionsInExtension()
            .frame(width: 158, height: 158)

        // ImageRenderer omits the selection views that WidgetKit cannot archive.
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = try XCTUnwrap(scenes.compactMap(\.keyWindow).first)
        let host = UIHostingController(rootView: view)
        window.addSubview(host.view)
        defer { host.view.removeFromSuperview() }
        host.view.layoutIfNeeded()

        func containsTextInput(_ view: UIView) -> Bool {
            view is UITextInput || view.subviews.contains(where: containsTextInput)
        }
        XCTAssertFalse(containsTextInput(host.view))
    }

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
                    """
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
            case "counter": XCTAssertEqual(program.revision, 6)
            case "travel": XCTAssertEqual(program.revision, 5)
            default: XCTAssertEqual(program.revision, 9)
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

    func testSubwayRevision4PreservesSavedColumnsUntilRefresh() throws {
        let program = try loadProgram("subway")
        XCTAssertEqual(program.revision, 9)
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

    func testInstancePickersFollowPerWidgetState() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let program = try loadProgram("counter")
        let defaults = try WidgetRuntime(program: program, language: .kit()).defaults
        let document = try WidgetStore(url: url, account: "copies")
            .install(program, digest: "d", defaults: defaults) { $0 }
        func values(_ collection: IntentItemCollection<String>) -> [[String]] {
            collection.sections.map { $0.items.map(\.value) }
        }

        let shared = try WidgetStore(url: url, account: "copies")
        XCTAssertEqual(values(try WidgetInstancePicker.documents(in: shared)), [[document.id]])
        XCTAssertEqual(try WidgetInstancePicker.choices(for: document.id, in: shared),
                       [WidgetInstanceChoice(id: WidgetInstancePicker.sharedInstance, title: "Shared")])
        XCTAssertTrue(try WidgetInstancePicker.choices(for: nil, in: shared).isEmpty)
        // A widget placed while the option was on keeps its row; without the option it reads Shared.
        XCTAssertEqual(try WidgetInstancePicker.choice(for: "unknown", in: shared).title, "Shared")

        let perWidget = try WidgetStore(url: url, account: "copies", perWidgetState: true)
        let unsaved = try XCTUnwrap(try perWidget.document(id: WidgetStore.address(document: document.id, instance: "a")))
        let copy = try perWidget.save(unsaved.state, for: unsaved)
        let copies = try WidgetInstancePicker.choices(for: document.id, in: perWidget)
        XCTAssertEqual(copies.map(\.title), ["Shared", "Counter 1", "New"])
        XCTAssertEqual(Array(copies.map(\.id).prefix(2)), [WidgetInstancePicker.sharedInstance, "a"])
        XCTAssertNotEqual(copies[2].id, try WidgetInstancePicker.choices(for: document.id, in: perWidget)[2].id)
        // A selected new instance is offered again until it exists, so it shows as selected.
        XCTAssertEqual(try WidgetInstancePicker.choices(for: document.id, current: "b", in: perWidget).last,
                       WidgetInstanceChoice(id: "b", title: "New"))
        XCTAssertEqual(try WidgetInstancePicker.choices(for: document.id, current: "a", in: perWidget).last?.title, "New")
        XCTAssertNotEqual(try WidgetInstancePicker.choices(for: document.id, current: "a", in: perWidget).last?.id, "a")
        XCTAssertTrue(try WidgetInstancePicker.choices(for: nil, in: perWidget).isEmpty)
        XCTAssertEqual(try WidgetInstancePicker.choice(for: "a", in: perWidget).title, "Counter 1")
        XCTAssertEqual(try WidgetInstancePicker.choice(for: "", in: perWidget).title, "Shared")
        XCTAssertEqual(try WidgetInstancePicker.choice(for: "unknown", in: perWidget).title, "New")
        XCTAssertEqual(WidgetInstancePicker.newInstance().title, "New")
        XCTAssertNil(WidgetInstancePicker.defaultChoice(in: shared))
        XCTAssertEqual(WidgetInstancePicker.defaultChoice(in: perWidget)?.title, "New")

        let addresses = try XCTUnwrap(values(try WidgetInstancePicker.documents(in: perWidget)).first)
        XCTAssertEqual(Array(addresses.prefix(2)), [document.id, copy.id])
        XCTAssertEqual(WidgetStore.components(of: addresses[2]).document, document.id)
    }

    func testExampleUpgradesKeepInstalledState() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try WidgetStore(url: url, account: "upgrades")
        let host = WidgetHost(store: store, kind: Demo.display, capabilities: ["location": { _ in .null }])
        let subway = try await runSubwayRefresh(loadProgram("subway"), network: FixtureNetwork(response: fixture()))
        let examples: [(String, Int, WidgetState)] = [
            ("counter", 3, ["count": 42]),
            ("travel", 2, ["passport": true, "wallet": false, "charger": true]),
            ("subway", 5, subway)
        ]
        for (key, revision, saved) in examples {
            let program = try loadProgram(key)
            var previous = program
            previous.revision = revision
            previous.kitVersion = 2
            let defaults = try WidgetRuntime(program: program, language: .kit()).defaults
            let installed = try store.install(previous, digest: "old", defaults: defaults) { $0 }
            try store.save(saved, for: installed)
            let updated = try await host.install(program, digest: "new")
            XCTAssertEqual(updated.id, installed.id)
            XCTAssertEqual(updated.program, program)
            XCTAssertEqual(updated.state, saved)
            XCTAssertNil(DynamicWidget(document: updated, now: subwayDate).failure)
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

        let counterProgram = try loadProgram("counter")
        let travelProgram = try loadProgram("travel")
        let travelDefaults = try WidgetRuntime(program: travelProgram, language: .kit()).defaults
        let familyProgram = WidgetProgram(
            programKey: "family", revision: 2, title: "Family",
            files: .init(
                layout: """
                    $count = 0
                    run = Button("Run", @Set($count, $count + 1), null, null, null, null, $family == "small")
                    root = Widget([Text("" + $count), run])
                    """
            )
        )
        let host = try WidgetHost.current()
        let counter = try await host.install(counterProgram, digest: UUID().uuidString)
        let travel = try await host.install(travelProgram, digest: UUID().uuidString)
        let family = try await host.install(familyProgram, digest: UUID().uuidString)
        XCTAssertEqual(try connection().document(id: counter.id)?.state["count"], 0)
        for size in WidgetProgram.Family.allCases {
            let add = try intent(counter, "Add one", family: size)
            _ = try await add.perform()
            _ = try await add.perform()
            XCTAssertEqual(try connection().document(id: counter.id)?.state["count"], 2)
            _ = try await intent(counter, "Reset", family: size).perform()
            XCTAssertEqual(try connection().document(id: counter.id)?.state["count"], 0)

            for item in ["Passport", "Charger", "Wallet"] {
                _ = try await intent(travel, item, family: size).perform()
                XCTAssertEqual(try connection().document(id: travel.id)?.state[item.lowercased()], true)
            }
            _ = try await intent(travel, "Clear list", family: size).perform()
            XCTAssertEqual(try connection().document(id: travel.id)?.state, travelDefaults)
        }
        do {
            _ = try await intent(family, "Run", family: .small).perform()
            XCTFail("A button disabled for the widget family must not execute.")
        } catch {}
        XCTAssertEqual(try connection().document(id: family.id)?.state["count"], 0)
        _ = try await intent(family, "Run", family: .large).perform()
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
        XCTAssertEqual(program.revision, 9)
        XCTAssertEqual(station, "Nostrand Av")
        XCTAssertEqual(lines.compactMap { $0["route"]?.stringValue }, ["A", "C"])
        XCTAssertEqual(groups.compactMap { $0["directionId"] }, [false, true])
        XCTAssertEqual(groups.compactMap { $0["direction"]?.stringValue },
                       ["Manhattan local via Central Park", "Brooklyn - Rockaway Express"])
        XCTAssertEqual(largeColumns, groups.map { .array([$0]) })
        XCTAssertEqual(soon.compactMap { $0["at"]?.numberValue }, [1_900_000_030, 1_900_000_060])
        XCTAssertEqual(mediumGroups.compactMap { $0["heading"]?.stringValue }, ["Manhattan", "Brooklyn"])
        let expectedLabels = [
            ["168 St", "168 St", "Inwood", "168 St", "Inwood", "168 St"],
            ["Far Rockaway", "Broadway", "Lefferts", "Euclid", "Far Rockaway", "Euclid"]
        ]
        for (index, group) in mediumGroups.prefix(expectedLabels.count).enumerated() {
            let trains = try XCTUnwrap(group["trains"]?.arrayValue)
            let large = try XCTUnwrap(group["largeTrains"]?.arrayValue)
            XCTAssertEqual(trains, Array(large.prefix(2)))
            XCTAssertEqual(large.compactMap { $0["label"]?.stringValue }, expectedLabels[index])
            XCTAssertEqual(group["divider"], index == 1 ? true : nil)
            let source = try XCTUnwrap(groups.dropFirst(index).first)
            let full = try XCTUnwrap(source["trains"]?.arrayValue)
            XCTAssertEqual(full.count, 6)
            XCTAssertEqual(large.map { $0["destination"] }, full.map { $0["destination"] })
            let times = full.compactMap { $0["at"]?.numberValue }
            XCTAssertEqual(times, times.sorted())
            for train in full {
                XCTAssertEqual(train["color"], "#0039A6")
                XCTAssertEqual(train["textColor"], "#FFFFFF")
            }
        }
        XCTAssertEqual(soon.compactMap { $0["destination"]?.stringValue }, ["168 St", "Far Rockaway-Mott Av"])
        let urls = await network.requestURLs()
        XCTAssertEqual(urls.count, 1)
        XCTAssertEqual(urls.first?.host(), "realtimerail.nyc")
        XCTAssertEqual(urls.first?.lastPathComponent, "A46")
        let encoded = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        for coordinate in ["40.680438", "-73.950426"] {
            XCTAssertFalse(urls.first?.absoluteString.contains(coordinate) == true)
            XCTAssertFalse(encoded.contains(coordinate))
        }

        let runtime = try WidgetRuntime(program: program, language: .kit())
        let state = try runtime.state(adopting: result)
        for family in WidgetProgram.Family.allCases {
            let tree = try runtime.evaluate(state: state, family: family, now: subwayDate)
            XCTAssertEqual(tree.arrivalCount, family == .small ? 2 : family == .medium ? 4 : 12)
            XCTAssertEqual(tree.timeCount, family == .small ? 0 : 1)
            XCTAssertEqual(tree.dividerCount, family == .medium ? 1 : 0)
            XCTAssertEqual(tree.texts.contains("Manhattan"), family != .small)
            XCTAssertEqual(tree.texts.contains("Far Rockaway"), family != .small)
            XCTAssertEqual(tree.texts.contains("Lefferts"), family == .large)
            XCTAssertFalse(tree.texts.contains("Far Rockaway-Mott Av"))
        }
    }

    func testSubwayDirectionFallbackAndExpiredArrivals() async throws {
        let program = try loadProgram("subway")
        let feed = Data("""
            {"stopTimes":[
              {"departure":{"time":"1900000120"},"trip":{"directionId":1}},
              {"arrival":{"time":"1900000090"},"trip":{"directionId":0}},
              {"arrival":{"time":"1900000040"},"trip":{"directionId":0}},
              {"arrival":{"time":"1899999900"},"headsign":"Expired","trip":{"directionId":0}}
            ]}
            """.utf8)
        let result = try await runSubwayRefresh(program, network: FixtureNetwork(response: feed))
        let groups = try XCTUnwrap(result["groups"]?.arrayValue)
        XCTAssertEqual(groups.compactMap { $0["direction"]?.stringValue }, ["Uptown", "Downtown"])
        let soon = try XCTUnwrap(result["soon"]?.arrayValue)
        XCTAssertEqual(soon.compactMap { $0["at"]?.numberValue }, [1_900_000_040, 1_900_000_090])
        XCTAssertEqual(soon.first?["destination"], "Uptown")
        let expired = subwayDate.addingTimeInterval(600)
        let empty = try await runSubwayRefresh(program, network: FixtureNetwork(response: feed), now: expired)
        let runtime = try WidgetRuntime(program: program, language: .kit())
        for family in program.families {
            let tree = try runtime.evaluate(state: empty, family: family, now: expired)
            XCTAssertTrue(tree.texts.contains("No arrivals — tap refresh"))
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
                    let filename = name.replacingOccurrences(of: ".png", with: "-\(appearance)\(suffix)-v\(document.program.revision).png")
                    let path = snapshots.appending(path: filename)
                    try data.write(to: path, options: .atomic)
                    print("WIDGET_SNAPSHOT_PATH=\(path.path)")
                }
            }
        }

        let subway = try loadSnapshotProgram("subway")
        let runtime = try WidgetRuntime(program: subway, language: .kit())
        let fixtureData = try fixture()
        var refreshedState = try await runSubwayRefresh(subway, network: FixtureNetwork(response: fixtureData))
        // Time uses the system clock, while arrival countdowns use the fixture's entry date.
        refreshedState["updated"] = .number(defaultSnapshotDate.timeIntervalSince1970 - 60)
        XCTAssertEqual(Set(refreshedState.keys), Set(runtime.defaults.keys))
        let refreshedSubway = try install(subway, state: refreshedState)

        // Exercise the actual shortening logic with a long heading and two-digit countdowns.
        let longFeed = String(decoding: fixtureData, as: UTF8.self)
            .replacingOccurrences(of: "Manhattan local via Central Park", with: "Northern Manhattan express")
        let longDate = subwayDate.addingTimeInterval(-14 * 60)
        var longState = try await runSubwayRefresh(subway, network: FixtureNetwork(response: Data(longFeed.utf8)),
                                                   now: longDate)
        longState["updated"] = refreshedState["updated"]
        XCTAssertEqual(longState["mediumGroups"]?.arrayValue?.first?["heading"], "Northern Manhattan")
        let longSubway = try install(subway, state: longState)
        let emptySubway = try install(subway, state: runtime.defaults)

        // State saved by subway revision 3, whose medium groups had no divider and two trains.
        var revision3State = refreshedState
        let groups = try XCTUnwrap(refreshedState["groups"]?.arrayValue)
        revision3State["mediumGroups"] = .array(try groups.map { group in
            let trains = try XCTUnwrap(group["trains"]?.arrayValue)
            return ["direction": try XCTUnwrap(group["direction"]), "trains": .array(Array(trains.prefix(2)))]
        })
        let revision3Subway = try install(subway, state: revision3State)

        for document in [emptySubway, longSubway, refreshedSubway, revision3Subway] {
            let widget = DynamicWidget(document: document, now: subwayDate)
            XCTAssertNil(widget.failure)
            for family in WidgetProgram.Family.allCases {
                let tree = try runtime.evaluate(state: document.state, family: family, now: subwayDate)
                let buttons = tree.addressedElements().filter { $0.element.typeName == "IconButton" }
                XCTAssertEqual(buttons.count, 1)
                let button = try XCTUnwrap(buttons.first)
                XCTAssertNotNil(tree.element(at: button.address)?.action(at: [.key("action")]))
            }
        }
        let revision3Medium = try runtime.evaluate(state: revision3Subway.state, family: .medium, now: subwayDate)
        XCTAssertEqual(revision3Medium.dividerCount, 0)
        XCTAssertEqual(revision3Medium.arrivalCount, 4)

        var vacationState = runtime.defaults
        vacationState["vacation"] = true
        let vacationSubway = try install(subway, state: vacationState)
        var failedState = refreshedState
        failedState["failed"] = true
        let failedSubway = try install(subway, state: failedState)
        let deniedState = try await ProgramScript.run(
            "refresh", in: subway.files.actions, state: refreshedState, now: subwayDate,
            capabilities: [
                "location": { _ in throw WidgetError.denied("Allow location in the app, then refresh.") },
                ProgramNetwork.capabilityName: { _ in XCTFail("should not fetch without location"); return .null }
            ],
            prelude: ProgramNetwork.prelude
        )
        XCTAssertEqual(deniedState["locationDenied"], true)
        XCTAssertEqual(deniedState["failed"], false)
        XCTAssertEqual(deniedState["station"], "")
        let deniedSubway = try install(subway, state: deniedState)

        let sizes: [(WidgetFamily, String, CGFloat, CGFloat)] = [
            (.systemSmall, "small", 158, 158),
            (.systemMedium, "medium", 338, 158),
            (.systemLarge, "large", 338, 354)
        ]
        for (family, name, width, height) in sizes {
            try render(refreshedSubway, family: family, width: width, height: height,
                       name: "subway-brooklyn-\(name).png", at: subwayDate)
            try render(deniedSubway, family: family, width: width, height: height,
                       name: "subway-location-denied-\(name).png", at: subwayDate)
            if family != .systemSmall {
                try render(longSubway, family: family, width: width, height: height,
                           name: "subway-long-\(name).png", at: longDate)
            }
        }
        try render(failedSubway, family: .systemSmall, width: 158, height: 158, name: "subway-failed-small.png")
        try render(revision3Subway, family: .systemMedium, width: 338, height: 158,
                   name: "subway-rev3-state-medium.png", at: subwayDate)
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
            actions: try String(contentsOf: directory.appending(path: "actions.js"), encoding: .utf8)
        )
    )
}

/// Two minutes before the first arrival in the Nostrand Av fixture.
private let subwayDate = Date(timeIntervalSince1970: 1_899_999_910)

private func fixture() throws -> Data {
    try Data(contentsOf: XCTUnwrap(Bundle(for: DemoTests.self).resourceURL).appending(path: "transiter.json"))
}

/// Runs subway's `refresh` with a fixed Brooklyn location and `network` answering `fetch`, through the
/// same `fetch` prelude that `WidgetHost` installs.
private func runSubwayRefresh(_ program: WidgetProgram, network: FixtureNetwork,
                              now: Date = subwayDate) async throws -> WidgetState {
    let capabilities: [String: ScriptCapability] = [
        "location": { _ in ["latitude": 40.680438, "longitude": -73.950426, "accuracy": 5] },
        ProgramNetwork.capabilityName: { await network.respond(to: $0) }
    ]
    return try await ProgramScript.run("refresh", in: program.files.actions,
                                       state: WidgetRuntime(program: program, language: .kit()).defaults,
                                       now: now, capabilities: capabilities, prelude: ProgramNetwork.prelude)
}

private func intent(_ document: WidgetDocument, _ label: String,
                    family: WidgetProgram.Family = .medium) throws -> ExecuteWidgetAction {
    let intent = ExecuteWidgetAction()
    intent.documentID = document.id
    intent.revision = document.program.revision
    let runtime = try WidgetRuntime(program: document.program, language: .kit())
    let now = Date.now
    let root = try runtime.evaluate(state: document.state, family: family, now: now)
    let control = try XCTUnwrap(root.addressedElements().first {
        guard case .string(let text)? = $0.element.props["label"]?.kind else { return false }
        return text.string == label
    })
    let kind: PressRequest.Kind
    if control.element.typeName == "Checkbox" {
        kind = .write(prop: "checked", key: label.lowercased(), formName: nil, value: "true", shown: "false")
    } else {
        kind = .action(label: label, plan: [.key("action")], validateForm: true, itemContext: nil, formName: nil)
    }
    intent.press = PressRequest(address: control.address, kind: kind).encoded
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
    var texts: [String] {
        addressedElements().compactMap { entry in
            guard case .string(let text)? = entry.element.props["text"]?.kind else { return nil }
            return text.string
        }
    }

    var arrivalCount: Int { texts.filter { $0 == "Now" || $0 == "m" }.count }
    var timeCount: Int { addressedElements().filter { $0.element.typeName == "Time" }.count }
    // The kit's Divider is horizontal. Subway uses a one-point-wide Box between directions.
    var dividerCount: Int {
        addressedElements().filter { entry in
            guard case .number(1)? = entry.element.props["width"]?.kind else { return false }
            return entry.element.typeName == "Box"
        }.count
    }
}
