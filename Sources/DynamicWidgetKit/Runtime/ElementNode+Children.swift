import OpenUILang

extension ElementNode {
    var actionKey: String? { statementId ?? componentId }

    var childElements: [ElementNode] {
        guard case .array(let values)? = props["children"]?.kind else { return [] }
        return values.items.flatMap { elements(in: $0) }
    }

    private func elements(in value: PropValue) -> [ElementNode] {
        switch value.kind {
        case .element(let element): [element]
        case .array(let values): values.items.flatMap { elements(in: $0) }
        default: []
        }
    }
}
