import Foundation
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

extension WidgetNode {
    /// This node and every node below it, in document order.
    var descendants: [WidgetNode] {
        switch kind {
        case .stack(_, _, _, let children): [self] + children.flatMap(\.descendants)
        case .button(_, _, _, let content): [self] + content.descendants
        default: [self]
        }
    }

    var texts: [String] {
        descendants.compactMap { if case .text(let text) = $0.kind { text } else { nil } }
    }

    /// Every button's action ID and whether it is enabled, in document order.
    var buttons: [(id: String, isEnabled: Bool)] {
        descendants.compactMap {
            if case .button(let id, let isEnabled, _, _) = $0.kind { (id, isEnabled) } else { nil }
        }
    }
}
