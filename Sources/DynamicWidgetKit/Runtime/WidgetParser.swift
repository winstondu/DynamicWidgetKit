import Foundation

// OpenUILang's streaming grammar tolerates unfinished input and duplicate
// definitions. Check every token before passing a complete document to it.
indirect enum WidgetSyntax: Sendable {
    case literal(WidgetValue)
    case decimal(Double)
    case name(String)
    case call(String, [WidgetSyntax])
    case list([WidgetSyntax])
    case not(WidgetSyntax)
    case sum([WidgetSyntax])
    case choice(WidgetSyntax, WidgetSyntax, WidgetSyntax)
}

struct WidgetParser {
    private typealias Scalar = Unicode.Scalar
    private var input: ArraySlice<Scalar>
    private var nesting = 0
    private var remaining = 512

    init(_ source: String) {
        input = Array(source.unicodeScalars)[...]
    }

    mutating func parse() throws -> [String: WidgetSyntax] {
        var statements = [String: WidgetSyntax]()
        while true {
            while take("\n") {}
            guard !input.isEmpty else { return statements }
            guard statements.count < 96 else { throw RuntimeError.limit }
            let name = try identifier()
            guard !name.hasPrefix("@"), !["true", "false", "null"].contains(name),
                  statements[name] == nil else { throw RuntimeError.statement }
            try require("=")
            statements[name] = try expression(0)
            guard input.isEmpty || take("\n") else { throw RuntimeError.syntax }
        }
    }

    private mutating func skipWhitespace() {
        while let c = input.first, c == " " || c == "\t" || c == "\r" || (c == "\n" && nesting > 0) {
            input.removeFirst()
        }
    }

    private mutating func take(_ symbol: Scalar) -> Bool {
        skipWhitespace()
        guard input.first == symbol else { return false }
        input.removeFirst()
        return true
    }

    private mutating func require(_ symbol: Scalar) throws {
        guard take(symbol) else { throw RuntimeError.syntax }
    }

    private func isLetter(_ c: Scalar) -> Bool {
        ("a"..."z").contains(c) || ("A"..."Z").contains(c) || c == "_"
    }

    private mutating func identifier() throws -> String {
        skipWhitespace()
        let start = input
        if input.first == "$" || input.first == "@" { input.removeFirst() }
        guard let first = input.first, isLetter(first) else { throw RuntimeError.syntax }
        while let c = input.first, isLetter(c) || ("0"..."9").contains(c) {
            input.removeFirst()
        }
        guard input.startIndex - start.startIndex <= 64 else { throw RuntimeError.limit }
        return String(String.UnicodeScalarView(start[..<input.startIndex]))
    }

    private mutating func expression(_ depth: Int) throws -> WidgetSyntax {
        var result = try primary(depth)
        if take("+") {
            var terms = [result]
            repeat {
                terms.append(try primary(depth))
                guard terms.count <= 24 else { throw RuntimeError.limit }
            } while take("+")
            result = .sum(terms)
        }
        if take("?") {
            let yes = try expression(depth + 1)
            try require(":")
            result = .choice(result, yes, try expression(depth + 1))
        }
        return result
    }

    private mutating func primary(_ depth: Int) throws -> WidgetSyntax {
        guard depth < 24, remaining > 0 else { throw RuntimeError.limit }
        remaining -= 1
        if take("!") { return .not(try primary(depth + 1)) }
        if take("(") {
            nesting += 1
            let value = try expression(depth + 1)
            try require(")")
            nesting -= 1
            return value
        }
        if take("[") { return .list(try arguments(ending: "]", depth: depth)) }
        if input.first == "\"" { return .literal(.string(try string())) }
        if let c = input.first, c == "-" || ("0"..."9").contains(c) { return try number() }
        let name = try identifier()
        if take("(") { return .call(name, try arguments(ending: ")", depth: depth)) }
        switch name {
        case "true": return .literal(.boolean(true))
        case "false": return .literal(.boolean(false))
        case "null": return .literal(.null)
        default: return .name(name)
        }
    }

    private mutating func arguments(ending: Scalar, depth: Int) throws -> [WidgetSyntax] {
        nesting += 1
        defer { nesting -= 1 }
        var values = [WidgetSyntax]()
        if take(ending) { return values }
        repeat { values.append(try expression(depth + 1)) } while take(",")
        try require(ending)
        return values
    }

    private mutating func string() throws -> String {
        let start = input
        input.removeFirst()
        while let c = input.popFirst() {
            if c == "\\" {
                guard input.popFirst() != nil else { throw RuntimeError.syntax }
            } else if c == "\"" {
                let raw = String(String.UnicodeScalarView(start[..<input.startIndex]))
                guard let value = try? JSONDecoder().decode(String.self, from: Data(raw.utf8)) else {
                    throw RuntimeError.syntax
                }
                guard value.utf8.count <= 4096 else { throw RuntimeError.limit }
                return value
            }
        }
        throw RuntimeError.syntax
    }

    private mutating func number() throws -> WidgetSyntax {
        let start = input
        while let c = input.first, "0123456789-.eE".unicodeScalars.contains(c) {
            input.removeFirst()
        }
        let raw = String(String.UnicodeScalarView(start[..<input.startIndex]))
        guard raw.utf8.count <= 32,
              let number = try? JSONDecoder().decode(Double.self, from: Data(raw.utf8)),
              number.isFinite else { throw RuntimeError.syntax }
        if let integer = Int(raw) {
            try RuntimeLimits.check(integer)
            return .literal(.integer(integer))
        }
        return .decimal(number)
    }
}
