import Foundation
import OpenUI
import OpenUILang
import SwiftUI
import Synchronization
import Testing
@testable import DynamicWidgetKit

@Test func librarySpecMatchesCoreFixture() throws {
    let fixture = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../DynamicWidgetCoreTests/Fixtures/kit-library.json")
    try OpenUI.checkSpec(KitLibrary.library, at: fixture)
}

@Suite @MainActor struct ExampleProgramTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test(arguments: ["counter", "travel", "subway"])
    func rendererAddressesAgreeWithCore(key: String) async throws {
        let program = try examples(key)
        #expect(program.programKey == key)
        #expect(program.kitVersion == WidgetProgram.kitVersion)
        #expect(try JSONEncoder().encode(program).count <= WidgetProgram.Limit.bundle)
        #expect(program.families == WidgetProgram.Family.allCases)
        let runtime = try WidgetRuntime(program: program, language: .kit())
        let state = key == "subway" ? Self.filledSubway : runtime.defaults
        for family in program.families {
            let root = try runtime.evaluate(state: state, family: family, now: Self.now)
            let controls = root.addressedElements().filter {
                ["Button", "IconButton", "Pressable", "Checkbox", "RadioGroup", "SegmentedControl"].contains($0.element.typeName)
            }
            let json = try JSONEncoder().encode(runtime.openUIState(state, family: family, now: Self.now))
            let snapshot = try OpenUISnapshot(library: KitLibrary.library, source: program.files.layout,
                                              state: OpenUIState(json: String(decoding: json, as: UTF8.self)))
            #expect(snapshot.hasRoot)
            #expect(snapshot.errors.isEmpty)
            let captured = Mutex<Set<PressRequest>>([])
            let view = OpenUISnapshotView(snapshot).openUIPressDelivery(.view { request, label in
                _ = captured.withLock { $0.insert(request) }
                return label
            })
            let size = CGSize(width: family == .small ? 158 : 338, height: family == .large ? 354 : 158)
            #expect(ViewTests.render(view, size: size) != nil)
            let requests = captured.withLock { $0 }
            #expect(Set(requests.map(\.address)) == Set(controls.map(\.address)))
            #expect(requests.count == ["counter": 2, "travel": 4, "subway": 1][key])
            for request in requests {
                let node = try #require(root.element(at: request.address))
                let label = try #require(node.string("label"))
                switch request.kind {
                case .action(let spoken, let plan, _, _, _):
                    #expect(spoken == label)
                    let path = try #require(plan)
                    #expect(node.action(at: path) != nil)
                case .write(let prop, _, _, _, let shown):
                    guard case .binding(let binding)? = node.props[prop]?.kind else {
                        Issue.record("Missing binding for \(label)")
                        continue
                    }
                    #expect(binding.target == "$" + label.lowercased())
                    #expect(shown == "false")
                }
                try await verify(request, label: label, runtime: runtime, family: family,
                                 state: label == "Reset" ? ["count": 10] : state)
            }
        }
    }

    private func verify(_ request: PressRequest, label: String, runtime: WidgetRuntime,
                        family: WidgetProgram.Family, state: WidgetState) async throws {
        let digest = WidgetRuntime.stateDigest(state)
        let result = try await runtime.perform(request, state: state, family: family, now: Self.now,
                                               frameDigest: digest) { call, current in
            #expect(call.function == (label == "Refresh" ? "refresh" : "clear"))
            #expect(current == state)
            return runtime.defaults
        }
        switch label {
        case "Add one":
            #expect(result.state["count"] == 1)
            let second = try await runtime.perform(request, state: result.state, family: family,
                                                   frameDigest: digest, execute: noScript)
            #expect(second.state["count"] == 2)
        case "Reset":
            #expect(result.state["count"] == 0)
        case "Clear list", "Refresh":
            #expect(result.ranScript)
            #expect(result.state == runtime.defaults)
        case "Passport", "Charger", "Wallet":
            #expect(result.state[label.lowercased()] == true)
            let next = try runtime.evaluate(state: result.state, family: family)
            #expect(next.texts.contains("1 of 3 packed"))
            let second = try await runtime.perform(request, state: result.state, family: family,
                                                   frameDigest: digest, execute: noScript)
            #expect(second.state[label.lowercased()] == false)
        default: Issue.record("Unexpected control \(label)")
        }
    }

    @Test func subwayArrivalsAndStatuses() throws {
        let runtime = try WidgetRuntime(program: examples("subway"), language: .kit())
        for family in runtime.program.families {
            let root = try runtime.evaluate(state: Self.filledSubway, family: family, now: Self.now)
            #expect(root.string("scheme") == "dark")
            #expect(root.string("background") == "#000000")
            #expect(root.texts.contains("Now"))
            #expect(root.texts.contains("1"))
            #expect(root.texts.contains("N"))
            if family != .small {
                #expect(root.texts.contains("Coney Island"))
                #expect(root.texts.contains("Manhattan"))
                #expect(root.texts.contains("16"))
                #expect(root.addressedElements().contains { $0.element.typeName == "Time" })
            }
            for (flag, text) in [
                ("failed", "No arrivals — tap refresh"),
                ("vacation", "Vacation mode — outside NYC"),
                ("locationDenied", "Location off")
            ] {
                var state = Self.filledSubway
                state[flag] = true
                let status = try runtime.evaluate(state: state, family: family)
                #expect(status.texts.contains(text))
                #expect(!status.texts.contains("Now"))
            }
        }
    }

    @Test func subwayLocationDeniedSetsFallbackState() async throws {
        let program = try examples("subway")
        let denied = try await ProgramScript.run(
            "refresh", in: program.files.actions, state: Self.filledSubway, now: Self.now,
            capabilities: ["location": { _ in throw WidgetError.denied("Allow location in the app, then refresh.") }],
            prelude: ProgramNetwork.prelude
        )
        #expect(denied["locationDenied"] == true)
        #expect(denied["failed"] == false)
        #expect(denied["vacation"] == false)
        #expect(denied["station"] == "")
        #expect(denied["updated"] == 0)

        struct LegacyPermissionError: LocalizedError {
            var errorDescription: String? { "Allow location in the app, then refresh." }
        }
        let legacyDenied = try await ProgramScript.run(
            "refresh", in: program.files.actions, state: Self.filledSubway, now: Self.now,
            capabilities: ["location": { _ in throw LegacyPermissionError() }],
            prelude: ProgramNetwork.prelude
        )
        #expect(legacyDenied["locationDenied"] == true)
        #expect(legacyDenied["failed"] == false)

        struct TimeoutError: LocalizedError {
            var errorDescription: String? { "Location timed out." }
        }
        let timedOut = try await ProgramScript.run(
            "refresh", in: program.files.actions, state: denied, now: Self.now,
            capabilities: ["location": { _ in throw TimeoutError() }],
            prelude: ProgramNetwork.prelude
        )
        #expect(timedOut["locationDenied"] == false)
        #expect(timedOut["failed"] == true)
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
            "locationDenied": false,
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

private extension ElementNode {
    func string(_ prop: String) -> String? {
        guard case .string(let value)? = props[prop]?.kind else { return nil }
        return value.string
    }

    var texts: [String] { addressedElements().compactMap { $0.element.string("text") } }
}
