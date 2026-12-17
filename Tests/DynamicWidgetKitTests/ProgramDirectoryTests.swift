import CryptoKit
import Foundation
import OpenUILang
import Testing
@testable import DynamicWidgetKit

/// Checks a directory of program sources: `Examples/Programs`, or the directory named by `DWK_PROGRAMS`.
/// `DWK_ONLY` limits the run to a comma-separated list of program keys.
/// `.agents/skills/creating-dynamic-widgets/scripts/widget-dev.sh` runs these.
struct ProgramDirectoryTests {
    static let environment = ProcessInfo.processInfo.environment
    static let root = environment["DWK_PROGRAMS"].map { URL(filePath: $0, directoryHint: .isDirectory) }
        ?? URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Examples/Programs")
    static let controls: Set = ["Button", "IconButton", "Pressable", "Checkbox", "RadioGroup", "SegmentedControl"]

    /// The Lucide names OpenUI's catalog knows, when its checkout is present. Other names draw a fallback icon.
    static let icons: Set<String>? = {
        struct Catalog: Decodable { let names: [String: String] }
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(
            path: "../../.build/checkouts/openui/packages/libraries/intelligent-ui-swift/Sources/OpenUIIntelligentUI/Lucide/catalog.json")
        return (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Catalog.self, from: $0) }.map { Set($0.names.keys) }
    }()

    /// The string a text component or labelled control shows.
    static func text(of element: ElementNode) -> String? {
        let prop = ["Text", "Title", "Caption", "Label", "Badge"].contains(element.typeName) ? "text"
            : ["Button", "Checkbox"].contains(element.typeName) ? "label" : ""
        return element.props[prop]?.stringValue
    }

    static func keys() throws -> [String] {
        let only = environment["DWK_ONLY"].flatMap { $0.isEmpty ? nil : Set($0.split(separator: ",").map(String.init)) }
        return try FileManager.default.contentsOfDirectory(atPath: root.path).sorted().filter {
            FileManager.default.fileExists(atPath: root.appending(path: $0).appending(path: "program.json").path)
                && only?.contains($0) != false
        }
    }

    /// Every fixture evaluates in every supported family, the scripts define every function the layout
    /// and manifest name, and the bundle fits. Prints what each family shows so text can be reviewed.
    @Test func validates() async throws {
        let keys = try Self.keys()
        #expect(!keys.isEmpty, "No program directories in \(Self.root.path)")
        for key in keys {
            let directory = Self.root.appending(path: key, directoryHint: .isDirectory)
            let program: WidgetProgram, runtime: WidgetRuntime, fixtures: [ProgramDirectory.Fixture]
            do {
                program = try ProgramDirectory.program(at: directory)
                runtime = try WidgetRuntime(program: program, language: .kit())
                fixtures = try ProgramDirectory.fixtures(at: directory, defaults: runtime.defaults)
            } catch {
                Issue.record("\(key): \(error)")
                continue
            }
            #expect(program.programKey == key, "\(key): programKey must equal the directory name")
            let size = try JSONEncoder().encode(program).count
            #expect(size <= WidgetProgram.Limit.bundle)
            let defined = try await ProgramScript.functionNames(in: program.files.actions)
            let missing = runtime.scriptFunctions.subtracting(defined).sorted()
            #expect(missing.isEmpty, "\(key): actions.js does not define \(missing)")
            var lines = ["", "\(key) revision \(program.revision): bundle \(size) of \(WidgetProgram.Limit.bundle) bytes, "
                + "families \(program.families.map(\.rawValue).joined(separator: " ")), "
                + "refresh \(program.refresh ?? "none"), digest \(ProgramDirectory.digest(program))"]
            for fixture in fixtures {
                for family in program.families {
                    do {
                        // Fixtures go through the same adoption a script's result does.
                        let state = try runtime.state(adopting: fixture.state)
                        let root = try runtime.evaluate(state: state, family: family, now: fixture.now)
                        let elements = root.addressedElements().map(\.element)
                        let texts = elements.compactMap { Self.text(of: $0) }
                        let pressable = elements.filter { Self.controls.contains($0.typeName) }
                        lines.append("  \(fixture.name) \(family.rawValue): \(elements.count) elements, "
                            + "\(pressable.count) controls, \(texts.count) strings, longest \(texts.map(\.count).max() ?? 0) characters")
                        lines.append("    " + texts.map { "\"\($0)\"" }.joined(separator: " "))
                        let unknown = Set(elements.compactMap { $0.props[$0.typeName == "Icon" ? "name" : "icon"]?.stringValue })
                            .subtracting(Self.icons ?? []).subtracting([""]).sorted()
                        if Self.icons != nil, !unknown.isEmpty {
                            lines.append("    WARNING: not Lucide icon names, a fallback icon is drawn: \(unknown.joined(separator: " "))")
                        }
                    } catch {
                        Issue.record("\(key)/\(fixture.name) \(family.rawValue): \(error)")
                    }
                }
            }
            print(lines.joined(separator: "\n"))
        }
    }

    /// Runs the `actions.js` function named by `DWK_RUN` for each program, as a refresh or `@Execute`
    /// would, and prints the adopted state and what each family then shows. `DWK_FIXTURE` names the
    /// starting state (default: the defaults), `DWK_ARGS` is the JSON for `ctx.args`, and `DWK_AFTER`
    /// moves `ctx.now` and the entry date that many milliseconds past the fixture's date. `fetch`
    /// reaches the manifest's hosts; permissions are unavailable, as in a widget without them.
    @Test(.enabled(if: environment["DWK_RUN"] != nil)) func runs() async throws {
        let function = try #require(Self.environment["DWK_RUN"])
        let arguments = try Self.environment["DWK_ARGS"].map { try JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }
        let name = Self.environment["DWK_FIXTURE"].flatMap { $0.isEmpty ? nil : $0 } ?? "default"
        for key in try Self.keys() {
            let directory = Self.root.appending(path: key, directoryHint: .isDirectory)
            let program = try ProgramDirectory.program(at: directory)
            let runtime = try WidgetRuntime(program: program, language: .kit())
            let fixture = try #require(ProgramDirectory.fixtures(at: directory, defaults: runtime.defaults)
                .first { $0.name == name }, "\(key) has no fixture \(name)")
            let now = fixture.now.addingTimeInterval((Double(Self.environment["DWK_AFTER"] ?? "") ?? 0) / 1_000)
            var capabilities = Dictionary(uniqueKeysWithValues: program.permissions.map { permission in
                (permission, { _ in throw WidgetError.script("\(permission) is unavailable here") } as ScriptCapability)
            })
            capabilities[ProgramNetwork.capabilityName] = ProgramNetwork.capability(allowing: program.network)
            let result = try await ProgramScript.run(
                function, in: program.files.actions, arguments: arguments ?? .object([:]),
                state: runtime.state(adopting: fixture.state), now: now,
                capabilities: capabilities, prelude: ProgramNetwork.prelude)
            let state = try runtime.state(adopting: result)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
            print("\n\(key) \(function) on \(name):\n" + String(decoding: try encoder.encode(state), as: UTF8.self))
            for family in program.families {
                let texts = try runtime.evaluate(state: state, family: family, now: now).addressedElements()
                    .compactMap { Self.text(of: $0.element) }
                print("  \(family.rawValue): " + texts.map { "\"\($0)\"" }.joined(separator: " "))
            }
        }
    }

    /// Installs each program into the store at `DWK_STORE`, as a catalog download would, so a Display
    /// widget can show it. `DWK_FIXTURE` names a fixture to save as the document's state.
    @Test(.enabled(if: environment["DWK_STORE"] != nil)) func installs() async throws {
        let url = URL(filePath: try #require(Self.environment["DWK_STORE"]))
        let host = WidgetHost(store: try WidgetStore(url: url, account: "local"), kind: "WidgetDisplay",
                              capabilities: ["location": { _ in throw WidgetError.script("location is unavailable here") }])
        for key in try Self.keys() {
            let directory = Self.root.appending(path: key, directoryHint: .isDirectory)
            let program = try ProgramDirectory.program(at: directory)
            var document: WidgetDocument
            do {
                document = try await host.install(program, digest: ProgramDirectory.digest(program))
            } catch WidgetError.conflict {
                Issue.record("\(key): revision \(program.revision) is already installed with different files, or a newer one is. Raise \"revision\".")
                continue
            }
            if let name = Self.environment["DWK_FIXTURE"], !name.isEmpty {
                let runtime = try WidgetRuntime(program: program, language: .kit())
                let fixture = try #require(ProgramDirectory.fixtures(at: directory, defaults: runtime.defaults)
                    .first { $0.name == name }, "\(key) has no fixture \(name)")
                document = try host.store.save(runtime.state(adopting: fixture.state), for: document)
            }
            print("INSTALLED \(key) revision \(document.program.revision) as document \(document.id), state version \(document.stateVersion)")
        }
    }
}

/// A program's source directory: `program.json`, `layout.openui`, `actions.js` and optional
/// `fixtures/<name>.json` states. Mirrors `Examples/WidgetDemo/Tests/ProgramSnapshotTests.swift`.
enum ProgramDirectory {
    struct Fixture {
        let name: String
        let state: WidgetState
        let now: Date
    }

    /// Assembles the download bundle as the catalog seed does, then decodes it as a download would be.
    static func program(at directory: URL) throws -> WidgetProgram {
        func read(_ name: String) throws -> Data { try Data(contentsOf: directory.appending(path: name)) }
        guard var bundle = try JSONSerialization.jsonObject(with: read("program.json")) as? [String: Any] else {
            throw WidgetError.unsupportedProgram("program.json")
        }
        bundle["files"] = [
            "layout.openui": String(decoding: try read("layout.openui"), as: UTF8.self),
            "actions.js": String(decoding: (try? read("actions.js")) ?? Data(), as: UTF8.self)
        ]
        return try JSONDecoder().decode(WidgetProgram.self, from: JSONSerialization.data(withJSONObject: bundle))
    }

    static func digest(_ program: WidgetProgram) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(program)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The default state, then each `fixtures/<name>.json` merged over the defaults. A fixture's optional
    /// `"$now"` (Unix milliseconds) sets the entry date. String values `"$now"`, `"$now+N"` and `"$now-N"`
    /// become that date in milliseconds plus N; `"$nowSec"`, `"$nowSec+N"` and `"$nowSec-N"` use seconds.
    static func fixtures(at directory: URL, defaults: WidgetState, now: Date = .now) throws -> [Fixture] {
        var result = [Fixture(name: "default", state: defaults, now: now)]
        let folder = directory.appending(path: "fixtures", directoryHint: .isDirectory)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        for name in names where name.hasSuffix(".json") {
            var values = try JSONDecoder().decode(WidgetState.self, from: Data(contentsOf: folder.appending(path: name)))
            let date = values.removeValue(forKey: "$now")?.numberValue.map { Date(timeIntervalSince1970: $0 / 1_000) } ?? now
            let state = defaults.merging(values.mapValues { resolve($0, now: date) }) { _, fixture in fixture }
            result.append(Fixture(name: String(name.dropLast(5)), state: state, now: date))
        }
        return result
    }

    private static func resolve(_ value: JSONValue, now: Date) -> JSONValue {
        switch value {
        case .array(let items): return .array(items.map { resolve($0, now: now) })
        case .object(let fields): return .object(fields.mapValues { resolve($0, now: now) })
        case .string(let text):
            for (prefix, scale) in [("$nowSec", 1.0), ("$now", 1_000.0)] where text.hasPrefix(prefix) {
                let offset = text.dropFirst(prefix.count)
                if offset.isEmpty { return .number((now.timeIntervalSince1970 * scale).rounded()) }
                if let first = offset.first, "+-".contains(first), let amount = Double(offset) {
                    return .number((now.timeIntervalSince1970 * scale).rounded() + amount)
                }
            }
            return value
        default: return value
        }
    }
}
