import DynamicWidgetKit
import DynamicWidgetKitIntents
import Foundation
import SwiftUI
import UIKit
import WidgetKit
import XCTest

/// Renders every program directory under `DWK_PROGRAMS` in each family, light and dark, for its default
/// state and each `fixtures/<name>.json`, and writes PNGs and `report.txt` under `DWK_SNAPSHOTS/<key>/`.
/// Skipped unless both variables are set; `xcodebuild` passes them with a `TEST_RUNNER_` prefix.
/// `DWK_ONLY` limits the run to a comma-separated list of program keys.
final class ProgramSnapshotTests: XCTestCase {
    /// The smallest Home Screen widget frames. Content gets 16 pt less on each side.
    static let sizes: [(family: WidgetFamily, name: String, size: CGSize)] = [
        (.systemSmall, "small", CGSize(width: 158, height: 158)),
        (.systemMedium, "medium", CGSize(width: 338, height: 158)),
        (.systemLarge, "large", CGSize(width: 338, height: 354))
    ]

    @MainActor
    func testProgramDirectorySnapshots() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let programs = environment["DWK_PROGRAMS"], let output = environment["DWK_SNAPSHOTS"] else {
            throw XCTSkip("Set TEST_RUNNER_DWK_PROGRAMS and TEST_RUNNER_DWK_SNAPSHOTS to render a program directory.")
        }
        let only = environment["DWK_ONLY"].flatMap { $0.isEmpty ? nil : Set($0.split(separator: ",").map(String.init)) }
        let root = URL(filePath: programs, directoryHint: .isDirectory)
        let keys = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted().filter {
            FileManager.default.fileExists(atPath: root.appending(path: $0).appending(path: "program.json").path)
                && only?.contains($0) != false
        }
        XCTAssertFalse(keys.isEmpty, "No program directories in \(programs)")
        for key in keys {
            let directory = root.appending(path: key, directoryHint: .isDirectory)
            let folder = URL(filePath: output, directoryHint: .isDirectory).appending(path: key, directoryHint: .isDirectory)
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            do {
                try snapshot(directory, into: folder)
            } catch {
                XCTFail("\(key): \(error)")
            }
        }
    }

    @MainActor
    private func snapshot(_ directory: URL, into folder: URL) throws {
        let program = try ProgramDirectory.program(at: directory)
        let runtime = try WidgetRuntime(program: program, language: .kit())
        var report = ["\(program.programKey) revision \(program.revision)",
                      "Sizes are points. 'needs' is the height the content wants at the frame's width.", ""]
        for fixture in try ProgramDirectory.fixtures(at: directory, defaults: runtime.defaults) {
            let document = WidgetDocument(id: program.programKey, title: program.title, program: program,
                                          state: fixture.state, stateVersion: 0, updatedAt: fixture.now)
            let widget = DynamicWidget(document: document, now: fixture.now)
            if let failure = widget.failure {
                XCTFail("\(program.programKey)/\(fixture.name): \(failure)")
                report.append("\(fixture.name): FAILED \(failure)")
                continue
            }
            var rows: [[UIImage]] = []
            for (appearance, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
                var row: [UIImage] = []
                for (family, name, size) in Self.sizes {
                    guard let supported = WidgetProgram.Family(rawValue: name), program.families.contains(supported) else { continue }
                    let content = DynamicWidgetView(widget: widget, family: family, displaySize: size)
                        .executesWidgetActionsInExtension()
                        .environment(\.colorScheme, scheme)
                    let renderer = ImageRenderer(content: content.frame(width: size.width, height: size.height, alignment: .topLeading))
                    renderer.scale = 3
                    let image = try XCTUnwrap(renderer.uiImage)
                    try XCTUnwrap(image.pngData())
                        .write(to: folder.appending(path: "\(fixture.name)-\(name)-\(appearance).png"), options: .atomic)
                    row.append(image)
                    guard appearance == "light" else { continue }
                    // With the width fixed and the height free, the content reports the height it wants.
                    let needed = ImageRenderer(content: content.frame(width: size.width)).uiImage?.size.height ?? 0
                    let natural = ImageRenderer(content: content).uiImage?.size.width ?? 0
                    var line = "\(fixture.name) \(name): frame \(Int(size.width))x\(Int(size.height)), needs \(Int(needed.rounded(.up))) high"
                    if needed > size.height + 1 {
                        line += "  <-- OVERFLOWS by \(Int((needed - size.height).rounded(.up))) pt: content is clipped or squeezed"
                        XCTFail("\(program.programKey)/\(fixture.name) \(name) needs \(needed) pt of height in a \(size.height) pt frame")
                    }
                    if natural > size.width + 1 {
                        line += "  (one line would need \(Int(natural.rounded(.up))) wide: some text wraps or truncates; check the PNG)"
                    }
                    report.append(line)
                }
                rows.append(row)
            }
            try sheet(rows).write(to: folder.appending(path: "\(fixture.name).png"), options: .atomic)
        }
        let text = report.joined(separator: "\n") + "\n"
        try text.write(to: folder.appending(path: "report.txt"), atomically: true, encoding: .utf8)
        print("PROGRAM_SNAPSHOTS=\(folder.path)\n\(text)")
    }

    /// One image per fixture: a light row and a dark row, each with every family side by side.
    private func sheet(_ rows: [[UIImage]]) throws -> Data {
        let gap: CGFloat = 12
        let width = rows.map { $0.reduce(gap) { $0 + $1.size.width + gap } }.max() ?? gap
        let heights = rows.map { $0.map(\.size.height).max() ?? 0 }
        let size = CGSize(width: width, height: heights.reduce(gap) { $0 + $1 + gap })
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(white: 0.5, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            var y = gap
            for (row, height) in zip(rows, heights) {
                var x = gap
                for image in row {
                    image.draw(in: CGRect(origin: CGPoint(x: x, y: y), size: image.size))
                    x += image.size.width + gap
                }
                y += height + gap
            }
        }
        return try XCTUnwrap(image.pngData())
    }
}

/// A program's source directory: `program.json`, `layout.openui`, `actions.js` and optional
/// `fixtures/<name>.json` states. Mirrors `Tests/DynamicWidgetKitTests/ProgramDirectoryTests.swift`.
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
