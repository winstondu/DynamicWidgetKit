import CryptoKit
import Foundation
import OpenUILang

extension WidgetRuntime {
    /// Fingerprint the persisted state only, independent of key order, family and timeline date.
    public static func stateDigest(_ state: WidgetState) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(state) else { return "" }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Re-evaluate on every save attempt. Only a position in a computed list requires the
    /// original state. Fixed controls can apply repeatedly to the latest saved values.
    public func perform(_ request: PressRequest, state: WidgetState, family: WidgetProgram.Family,
                        now: Date = .now, frameDigest: String,
                        execute: (ScriptCall, WidgetState) async throws -> WidgetState)
        async throws -> (state: WidgetState, ranScript: Bool) {
        let root = try evaluate(state: state, family: family, now: now)
        guard let element = root.element(at: request.address) else { throw WidgetError.unknownAction }
        if case .bool(true)? = element.props["disabled"]?.kind { throw WidgetError.unknownAction }

        let plan: ActionPlan
        switch request.kind {
        case .action(_, let path, _, _, _):
            guard let action = path.flatMap(element.action(at:)) ?? element.action(at: [.key("action")]) else {
                throw WidgetError.unknownAction
            }
            try checkFrame(request, state: state, frameDigest: frameDigest)
            plan = action
        case .write(let prop, _, _, let value, let shown):
            guard case .binding(let binding)? = element.props[prop]?.kind,
                  let key = layout.stateKey(binding.target) else { throw WidgetError.unknownAction }
            try checkFrame(request, state: state, frameDigest: frameDigest)
            var next = state
            let current = (state[key] ?? defaults[key])?.fieldValue
            next[key] = try fieldWrite(value, shown: shown, current: current)
            return (try self.state(adopting: next), false)
        }

        var state = defaults.merging(state) { _, saved in saved }
        var ranScript = false
        for step in plan.steps {
            switch step {
            case .set(let target, let expression):
                let value = try layout.evaluate(state, family: family, now: now) {
                    $0.evaluate(expression, $1)
                }
                state[String(target.dropFirst())] = try JSONValue(value)
            case .reset(let targets):
                for target in targets.map({ String($0.dropFirst()) }) { state[target] = layout.declared[target] }
            case .custom("Execute", let params):
                ranScript = true
                guard case .string(let function)? = params["function"]?.kind else { throw WidgetError.unknownAction }
                let arguments = try params["args"].map(JSONValue.init) ?? .object([:])
                state = try self.state(adopting: await execute(ScriptCall(function: function.string, arguments: arguments), state))
            default:
                throw WidgetError.unknownAction
            }
        }
        return (try self.state(adopting: state), ranScript)
    }

    private func checkFrame(_ request: PressRequest, state: WidgetState, frameDigest: String) throws {
        if request.address.isPositional && Self.stateDigest(state) != frameDigest {
            throw WidgetError.conflict
        }
    }

    private func fieldWrite(_ encoded: String, shown: String?, current: JSONValue?) throws -> JSONValue {
        func decode(_ json: String) throws -> JSONValue {
            guard let value = try? JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)) else {
                throw WidgetError.unknownAction
            }
            return value
        }

        let value = try decode(encoded)
        if let previous = try shown.map(decode)?.boolValue, value.boolValue == !previous,
           let current = current?.boolValue, current != previous {
            return .bool(!current)
        }
        return value
    }
}
