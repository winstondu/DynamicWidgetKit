import Foundation
import OpenUILang

struct EvaluationState {
    let raw: WidgetState

    init(_ state: WidgetState, family: WidgetProgram.Family, now: Date) {
        var values = Dictionary(uniqueKeysWithValues: state.map { ("$" + $0.key, $0.value) })
        values["$family"] = .string(family.rawValue)
        values["$now"] = .number(now.timeIntervalSince1970 * 1000)
        raw = values
    }

    /// Match StateStore.evaluationState exactly: unwrap one level of each top-level field.
    var unwrapped: PropObject {
        PropObject(raw.map { ($0.key, $0.value.fieldValue.propValue) })
    }
}

extension JSONValue {
    var fieldValue: JSONValue { self["value"] ?? self }

    /// State data; an element, action or binding is `invalidState`.
    init(_ value: PropValue) throws {
        switch value.kind {
        case .null: self = .null
        case .bool(let flag): self = .bool(flag)
        case .number(let number): self = .number(number)
        case .string(let text): self = .string(text.string)
        case .array(let items): self = .array(try items.items.map(JSONValue.init))
        case .object(let object):
            self = .object(try Dictionary(uniqueKeysWithValues: object.entries.filter { !$0.value.isAbsent }
                .map { ($0.key, try JSONValue($0.value)) }))
        case .element, .action, .binding: throw WidgetError.invalidState
        }
    }

    var propValue: PropValue {
        switch self {
        case .null: .null
        case .bool(let flag): .bool(flag)
        case .number(let number): .number(number)
        case .string(let text): .string(text)
        case .array(let items): .list(items.map(\.propValue))
        case .object(let object): .record(object.map { ($0.key, $0.value.propValue) })
        }
    }
}
