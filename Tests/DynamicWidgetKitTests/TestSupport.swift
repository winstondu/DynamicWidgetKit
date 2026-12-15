import Foundation
import OpenUILang
@testable import DynamicWidgetKit

func testProgram(
    _ layout: String,
    actions: String = "",
    state: WidgetState = [:],
    permissions: [String] = [],
    network: [String] = [],
    refresh: String? = nil,
    families: [String] = ["small", "medium", "large"]
) -> WidgetProgram {
    WidgetProgram(
        programKey: "test", revision: 1, title: "Test", summary: "",
        permissions: permissions, network: network, families: families,
        refresh: refresh, layout: layout, actions: actions, initialState: state
    )
}

func descendants(of root: ElementNode) -> [ElementNode] {
    var nodes = [root]
    for (_, value) in root.props.entries {
        switch value.kind {
        case .element(let child):
            nodes += descendants(of: child)
        case .array(let array):
            for item in array.items {
                if case .element(let child) = item.kind { nodes += descendants(of: child) }
            }
        default:
            break
        }
    }
    return nodes
}

func stringValue(_ element: ElementNode, _ key: String) -> String? {
    guard case .string(let value)? = element.props[key]?.kind else { return nil }
    return value.string
}

func actionKey(_ label: String, in root: ElementNode) throws -> String {
    guard let button = descendants(of: root).first(where: {
        $0.typeName == "Button" && stringValue($0, "label") == label
    }), let statementId = button.statementId else {
        throw TestFailure.missingAction(label)
    }
    return statementId
}

enum TestFailure: Error {
    case missingAction(String)
}
