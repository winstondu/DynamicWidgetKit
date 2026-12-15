extension WidgetCompiler {
    // Check both operands of a conditional, including the branch that is
    // unreachable at installation. Only the selected operand runs at tap time.
    mutating func check(_ syntax: WidgetSyntax, as expected: String) throws {
        expressions += 1
        guard expressions <= 1024 else { throw RuntimeError.limit }
        let type = expected == "progress" ? "integer" : expected
        switch syntax {
        case .literal(let value):
            guard value.schemaType == type else { throw RuntimeError.state }
            if expected == "progress", case .integer(let number) = value, !(0...1).contains(number) {
                throw RuntimeError.progress
            }
        case .decimal(let number):
            guard expected == "progress", (0...1).contains(number) else { throw RuntimeError.progress }
        case .name(let name):
            guard name.hasPrefix("$"), schema[String(name.dropFirst())] == type else { throw RuntimeError.state }
        case .not(let input):
            guard type == "boolean" else { throw RuntimeError.state }
            try check(input, as: "boolean")
        case .sum(let terms):
            guard type == "integer" || type == "string" else { throw RuntimeError.state }
            for term in terms { try check(term, as: type) }
        case .choice(let condition, let yes, let no):
            try check(condition, as: "boolean")
            try check(yes, as: expected)
            try check(no, as: expected)
        case .call, .list:
            throw RuntimeError.component
        }
    }
}

extension WidgetSyntax {
    func evaluate(_ state: WidgetState) throws -> WidgetValue {
        switch self {
        case .literal(let value): return value
        case .name(let key):
            guard let value = state[String(key.dropFirst())] else { throw RuntimeError.state }
            return value
        case .not(let input):
            return .boolean(try !input.boolean(state))
        case .choice(let condition, let yes, let no):
            return try condition.boolean(state) ? yes.evaluate(state) : no.evaluate(state)
        case .sum(let terms):
            var result = try terms[0].evaluate(state)
            for term in terms.dropFirst() {
                switch (result, try term.evaluate(state)) {
                case (.integer(let left), .integer(let right)):
                    // Each operand is a checked 53-bit integer.
                    try RuntimeLimits.check(left + right)
                    result = .integer(left + right)
                case (.string(let left), .string(let right)):
                    guard left.utf8.count + right.utf8.count <= 4096 else { throw RuntimeError.limit }
                    result = .string(left + right)
                default:
                    throw RuntimeError.state
                }
            }
            return result
        case .decimal, .call, .list:
            throw RuntimeError.state
        }
    }

    func string(_ state: WidgetState) throws -> String {
        guard case .string(let value) = try evaluate(state) else { throw RuntimeError.state }
        return value
    }

    func boolean(_ state: WidgetState) throws -> Bool {
        guard case .boolean(let value) = try evaluate(state) else { throw RuntimeError.state }
        return value
    }

    func progress(_ state: WidgetState) throws -> Double {
        switch self {
        case .decimal(let value):
            return value
        case .choice(let condition, let yes, let no):
            return try condition.boolean(state) ? yes.progress(state) : no.progress(state)
        default:
            guard case .integer(let value) = try evaluate(state), (0...1).contains(value) else {
                throw RuntimeError.progress
            }
            return Double(value)
        }
    }
}
