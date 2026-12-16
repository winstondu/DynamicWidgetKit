import Foundation
import OpenUILang
import Testing
@testable import DynamicWidgetCore

func testProgram(layout: String, actions: String = "", state: WidgetState = [:], permissions: [String] = [],
                 network: [String] = [], refresh: String? = nil,
                 families: [WidgetProgram.Family] = WidgetProgram.Family.allCases) -> WidgetProgram {
    WidgetProgram(programKey: "test", revision: 1, title: "Test", permissions: permissions, network: network,
                  families: families, refresh: refresh,
                  files: WidgetProgram.Files(layout: layout, actions: actions, state: state))
}

/// The reason of the `invalidLayout` error that `body` throws, or nil when it throws nothing else.
func invalidLayoutReason(_ body: () throws -> Any) -> String? {
    do {
        _ = try body()
        return nil
    } catch WidgetError.invalidLayout(let reason) {
        return reason
    } catch {
        return nil
    }
}

/// Use the same generated spec as the renderer, with test implementations for the calls under test.
private let language = Result {
    let file = try #require(Bundle.module.url(forResource: "kit-library", withExtension: "json", subdirectory: "Fixtures"))
    return try WidgetLanguage(specJSON: String(contentsOf: file, encoding: .utf8), functions: [
        "Upper": LibraryFunction { args in .string(args["text"]?.toJSString().string.uppercased() ?? "") },
        "Format": LibraryFunction { _ in throw WidgetError.invalidState }
    ])
}

func testRuntime(program: WidgetProgram) throws -> WidgetRuntime {
    try WidgetRuntime(program: program, language: language.get())
}

extension WidgetRuntime {
    /// Capture the same address and action path that a renderer would send from the initial frame.
    func press(_ index: Int = 0, family: WidgetProgram.Family = .small) throws -> PressRequest {
        let tree = try evaluate(state: defaults, family: family)
        let buttons = tree.addressedElements().filter { $0.element.props["action"] != nil }
        try #require(buttons.indices.contains(index))
        let (address, element) = buttons[index]
        let plan = try #require(element.action(at: [.key("action")]))
        let path = try #require(element.path(ofAction: plan))
        return PressRequest(address: address, kind: .action(label: "", plan: path, validateForm: true,
                                                            itemContext: nil, formName: nil))
    }

    func apply(_ request: PressRequest, state: WidgetState = [:], now: Date = .now)
        async throws -> (state: WidgetState, ranScript: Bool) {
        try await perform(request, state: state, family: .small, now: now, frameDigest: Self.stateDigest(defaults)) { _, state in
            Issue.record("Unexpected script")
            return state
        }
    }
}
