import Foundation

/// `@Format` and `@FormatDate`, ported from OpenUI's intelligent-ui-swift library
/// (Functions/TextFunctions.swift, DateFunctions.swift, CivilDate.swift and DateParser.swift, whose
/// date grammar is ported whole). The one
/// intended difference: OpenUI writes en-US text, these write `locale`'s. Invalid input throws, which
/// OpenUILang reports and the runtime turns into `invalidLayout`.
enum Formatting {
    enum Kind: String { case number, currency, percent, compact }
    enum DateStyle: String { case date, short, long, weekday, month, time, datetime, iso }
    enum DateInput { case text(String), number(Double) }

    // MARK: @Format

    /// `value` as text. `decimals` caps the fraction digits (default 2; 1 for percent and compact) and
    /// only currency pads to it. Percent appends a percent sign without scaling (45 is 45%). Compact
    /// abbreviates thousands; with a non-empty currency it is a compact amount.
    static func format(_ value: Double, kind: Kind?, decimals: Double?, currency: String?, locale: Locale) throws -> String {
        guard value.isFinite else { throw WidgetError.invalidLayout("value is not a finite number") }
        let compact = kind == .compact
        let places = decimals.map { Int(Swift.min(10, Swift.max(0, $0))) } ?? (compact || kind == .percent ? 1 : 2)
        let digits = 0...places
        let rule = FloatingPointRoundingRule.toNearestOrAwayFromZero
        if kind == .currency || (compact && currency?.isEmpty == false) {
            var style = FloatingPointFormatStyle<Double>.Currency(code: currencyCode(currency), locale: locale).rounded(rule: rule)
            style = compact ? style.notation(.compactName).precision(.fractionLength(digits))
                : style.precision(.fractionLength(places))
            return value.formatted(style)
        }
        if kind == .percent {
            return value.formatted(FloatingPointFormatStyle<Double>.Percent(locale: locale).scale(1)
                .precision(.fractionLength(digits)).rounded(rule: rule))
        }
        var style = FloatingPointFormatStyle<Double>(locale: locale).precision(.fractionLength(digits)).rounded(rule: rule)
        if compact { style = style.notation(.compactName) }
        return value.formatted(style)
    }

    /// OpenUI's `currencyPrefix`: three ASCII letters after upper-casing, else USD.
    private static func currencyCode(_ currency: String?) -> String {
        guard let currency, currency.unicodeScalars.prefix(4).count <= 3 else { return "USD" }
        let code = currency.uppercased()
        guard code.utf8.count == 3, code.utf8.allSatisfy({ (65...90).contains($0) }) else { return "USD" }
        return code
    }

    // MARK: @FormatDate

    /// A "YYYY-MM-DD" calendar date (formatted in UTC, so its day never shifts), any other date text
    /// JavaScript's `Date` reads, or a timestamp in milliseconds (both formatted in `timeZone`). `iso` is the "YYYY-MM-DD" day.
    static func formatDate(_ input: DateInput, style: DateStyle?, locale: Locale, timeZone: TimeZone) throws -> String {
        let (milliseconds, zone) = try instant(input, zone: timeZone)
        let style = style ?? .date
        if style == .iso {
            let wall = milliseconds + offset(zone, at: milliseconds)
            let civil = CivilDate(day: floorDiv(wall, millisecondsPerDay))
            // Date.UTC reads the years 0 through 99 as 1900 through 1999.
            let day = CivilDate.days(year: (0...99).contains(civil.year) ? 1900 + civil.year : civil.year,
                                     month: civil.month, date: civil.date)
            guard (-dayLimit...dayLimit).contains(day) else { throw WidgetError.invalidLayout("Invalid Date") }
            return String(CivilDate(day: day).iso.prefix(10))
        }
        let template = switch style {
        case .date: "yMMMd"
        case .short: "MMMd"
        case .long: "yMMMMEEEEd"
        case .weekday: "EEE"
        case .month: "yMMM"
        case .time: "jmm"
        case .datetime, .iso: "MMMdjmm"
        }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = zone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: Date(timeIntervalSince1970: Double(milliseconds) / 1000))
    }

    private static let millisecondsPerDay = 86_400_000
    private static let dayLimit = 100_000_000

    /// Unix milliseconds and the zone they are read in: UTC for a calendar date, else `zone`.
    private static func instant(_ input: DateInput, zone: TimeZone) throws -> (Int, TimeZone) {
        switch input {
        case .number(let number):
            guard let milliseconds = clip(number) else { throw WidgetError.invalidLayout("invalid date \"\(text(number))\"") }
            return (milliseconds, zone)
        case .text(let text):
            if let (y, m, d) = plainDate(text) {
                let day = CivilDate.days(year: y < 100 ? 1900 + y : y, month: m, date: d)
                let civil = CivilDate(day: day)
                guard civil.month == m, civil.date == d else { throw WidgetError.invalidLayout("invalid date \"\(text)\"") }
                return (day * millisecondsPerDay, .gmt)
            }
            guard let milliseconds = milliseconds(text, in: zone) else {
                throw WidgetError.invalidLayout("invalid date \"\(text)\"")
            }
            return (milliseconds, zone)
        }
    }

    /// The number as JavaScript's `String(n)` writes the common cases.
    private static func text(_ number: Double) -> String {
        if number.isNaN { return "NaN" }
        if number.isInfinite { return number < 0 ? "-Infinity" : "Infinity" }
        return number.rounded(.towardZero) == number && abs(number) < 1e18 ? String(Int(number)) : String(number)
    }

    /// ECMAScript's TimeClip.
    private static func clip(_ milliseconds: Double) -> Int? {
        guard abs(milliseconds) <= Double(dayLimit * millisecondsPerDay) else { return nil }
        return Int(milliseconds)
    }

    private static func offset(_ zone: TimeZone, at milliseconds: Int) -> Int {
        zone.secondsFromGMT(for: Date(timeIntervalSince1970: Double(milliseconds) / 1000)) * 1000
    }

    /// Exactly "YYYY-MM-DD" after trimming JavaScript white space.
    private static func plainDate(_ text: String) -> (Int, Int, Int)? {
        let units = Array(text.utf16)
        guard let first = units.firstIndex(where: { !isJSWhitespace($0) }),
              let last = units.lastIndex(where: { !isJSWhitespace($0) }), last - first + 1 == 10 else { return nil }
        var input = DateScanner(units[first...last])
        guard let y = input.number(4), input.skip(.minus), let m = input.number(2),
              input.skip(.minus), let d = input.number(2), input.peek == .end else { return nil }
        return (y, m, d)
    }

    /// `trim`'s white space in JavaScript.
    private static func isJSWhitespace(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: true
        default: false
        }
    }

    // `new Date(text)` as OpenUI's DateParser.swift reads it (Bun's JavaScriptCore): ISO date-times,
    // then the legacy English date grammar ("Oct 9, 2026", "10/9/2026 9:30 PM").

    private static let limit = dayLimit * millisecondsPerDay

    /// Unix milliseconds, or nil when `text` is not a date. Without an offset it is wall time in `zone`.
    private static func milliseconds(_ text: String, in zone: TimeZone) -> Int? {
        guard let parsed = parsedInstant(text) else { return nil }
        let wall = parsed.milliseconds
        let offsetMilliseconds: Int
        if let explicit = parsed.offsetSeconds {
            offsetMilliseconds = explicit * 1000
        } else {
            guard abs(wall) <= limit + millisecondsPerDay else { return nil }
            let lookup: Int
            if abs(wall) > limit {
                // Bun looks up the offset in an equivalent civil year just outside TimeClip.
                let day = wall < 0 ? CivilDate.days(year: 2027, month: 4, date: 19)
                                   : CivilDate.days(year: 2008, month: 9, date: 13)
                lookup = day * millisecondsPerDay + floorMod(wall, millisecondsPerDay)
            } else {
                lookup = wall
            }
            // At gaps and overlaps Date takes the offset before the transition.
            let before = offset(zone, at: lookup - millisecondsPerDay)
            let candidate = offset(zone, at: lookup - before)
            offsetMilliseconds = offset(zone, at: lookup - candidate) == candidate ? candidate : before
        }
        return clip(Double(wall - offsetMilliseconds))
    }

    private struct Instant {
        let milliseconds: Int
        /// nil means wall time in the viewer's zone.
        let offsetSeconds: Int?
    }

    private static func parsedInstant(_ text: String) -> Instant? {
        var input = DateScanner(Array(text.utf16)[...])
        var fields = DayFields()
        // The common ISO prefix; a non-ISO suffix falls back to the legacy grammar with the fields
        // already read. After T, a malformed time is invalid.
        if input.peek == .minus || input.peek == .plus {
            let sign = input.pop() == .minus ? -1 : 1
            guard let year = input.number(6), year != 0 || sign > 0 else { return legacy(&input, fields: fields) }
            fields.parts.append(sign * year)
        } else if let year = input.number(4) {
            fields.parts.append(year)
        } else {
            return legacy(&input, fields: fields)
        }
        if input.skip(.minus) {
            guard let month = input.number(2, in: 1...12) else { return legacy(&input, fields: fields) }
            fields.parts.append(month)
            if input.skip(.minus) {
                guard let date = input.number(2, in: 1...31) else { return legacy(&input, fields: fields) }
                fields.parts.append(date)
            }
        }
        guard input.skip(.word("t")) else {
            if input.peek == .end { return fields.instant(iso: true, time: 0, offset: 0) }
            return legacy(&input, fields: fields)
        }
        guard let h = input.number(2, in: 0...24), input.skip(.colon),
              let m = input.number(2, in: 0...(h == 24 ? 0 : 59)) else { return nil }
        var sec = 0, ms = 0
        if input.skip(.colon) {
            guard let s = input.number(2, in: 0...(h == 24 ? 0 : 59)) else { return nil }
            sec = s
            if input.skip(.dot) {
                guard case let .digits(n) = input.pop(), h < 24 || n.value == 0 else { return nil }
                ms = n.milliseconds
            }
        }
        var offset: Int?
        if input.skip(.word("z")) {
            offset = 0
        } else if input.peek == .plus || input.peek == .minus {
            let sign = input.pop() == .minus ? -1 : 1
            let hours: Int, minutes: Int
            if let hhmm = input.number(4) {
                hours = hhmm / 100
                minutes = hhmm % 100
            } else {
                guard let hh = input.number(2), input.skip(.colon), let mm = input.number(2) else { return nil }
                hours = hh
                minutes = mm
            }
            guard hours < 24 && minutes < 60 else { return nil }
            offset = sign * (hours * 60 + minutes) * 60
        }
        guard input.peek == .end else { return nil }
        return fields.instant(iso: true, time: ((h * 60 + m) * 60 + sec) * 1000 + ms, offset: offset)
    }

    private struct DayFields {
        /// At most three.
        var parts: [Int] = []
        var namedMonth: Int?

        func instant(iso: Bool, time: Int, offset: Int?) -> Instant? {
            guard let first = parts.first else { return nil }
            let second = parts.dropFirst().first, third = parts.dropFirst(2).first
            var year: Int
            let month: Int, date: Int
            if let namedMonth {
                month = namedMonth
                if (1...31).contains(first) {
                    date = first
                    year = second ?? 1
                } else {
                    year = first
                    date = second ?? 1
                }
            } else if iso || !(1...31).contains(first) {
                year = first
                month = second ?? 1
                date = third ?? 1
            } else {
                month = first
                date = second ?? 1
                year = third ?? 1
            }
            if !iso && (0...99).contains(year) { year += year < 50 ? 2000 : 1900 }
            guard (-272_000...276_000).contains(year), (1...12).contains(month), (1...31).contains(date) else { return nil }
            return Instant(milliseconds: CivilDate.days(year: year, month: month, date: date) * millisecondsPerDay + time,
                           offsetSeconds: offset)
        }
    }

    private static let monthNames = ["jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6,
                                     "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12]
    private static let zoneNames = ["ut": 0, "utc": 0, "gmt": 0, "z": 0, "cdt": -5, "cst": -6, "edt": -4, "est": -5,
                                    "mdt": -6, "mst": -7, "pdt": -7, "pst": -8]

    private struct LegacyZone {
        var sign = 1
        var hours: Int?
        var minutes: Int?

        var isUTC: Bool { hours == 0 && minutes == 0 }
        var needsMinute: Bool { hours != nil && minutes == nil }

        /// Bun multiplies legacy offsets in unsigned 32-bit seconds, then checks the signed range.
        var seconds: Int? {
            guard let hours else { return nil }
            let value = UInt32(truncatingIfNeeded: hours * 3600 + (minutes ?? 0) * 60)
            return value <= Int32.max ? sign * Int(value) : nil
        }

        mutating func read(sign: Int, input: inout DateScanner) -> Bool {
            self.sign = sign
            var number: DateDigits?
            if case let .digits(n) = input.peek {
                number = n
                _ = input.pop()
            }
            if input.skip(.colon) {
                hours = number?.value ?? 0
                minutes = nil
                return true
            }
            guard let number, number.width <= 4 else { return false }
            hours = number.width <= 2 ? number.value : number.value / 100
            minutes = number.width <= 2 ? 0 : number.value % 100
            return true
        }
    }

    private static func legacy(_ input: inout DateScanner, fields initial: DayFields) -> Instant? {
        var fields = initial
        var time: [Int] = [] // hour, minute, second, millisecond
        var meridiem: Int?
        var zone = LegacyZone()
        var seenNumber = !fields.parts.isEmpty
        while input.peek != .end {
            let token = input.pop()
            switch token {
            case let .digits(digits):
                seenNumber = true
                let n = digits.value
                let expectingTime = ((1...2).contains(time.count) && n < 60) || (time.count == 3 && n < 1000)
                if input.skip(.colon) {
                    if input.skip(.colon) {
                        guard time.isEmpty else { return nil }
                        time = [n, 0]
                    } else {
                        guard time.count < 4 else { return nil }
                        time.append(n)
                    }
                } else if input.skip(.dot), expectingTime {
                    guard case let .digits(fraction) = input.pop() else { return nil }
                    time.append(n)
                    if time.count < 4 { time.append(fraction.milliseconds) }
                    while time.count < 4 { time.append(0) }
                } else if zone.needsMinute, n < 60 {
                    zone.minutes = n
                } else if expectingTime {
                    time.append(n)
                    while time.count < 4 { time.append(0) }
                    switch input.peek {
                    case .end, .space, .plus, .minus, .word("z"): break
                    default: return nil
                    }
                } else {
                    guard fields.parts.count < 3 else { return nil }
                    fields.parts.append(n)
                    _ = input.skip(.minus)
                }
            case let .word(word):
                if let month = monthNames[String(word.prefix(3))] {
                    fields.namedMonth = month
                    _ = input.skip(.minus)
                } else if !time.isEmpty && (word == "am" || word == "pm") {
                    meridiem = word == "pm" ? 12 : 0
                } else if seenNumber, let hours = zoneNames[word] {
                    zone = LegacyZone(sign: hours < 0 ? -1 : 1, hours: abs(hours), minutes: 0)
                } else {
                    if seenNumber { return nil }
                    if case .digits = input.peek { return nil }
                }
            case .minus, .plus:
                guard zone.isUTC || !time.isEmpty else {
                    if seenNumber { return nil }
                    continue
                }
                guard zone.read(sign: token == .minus ? -1 : 1, input: &input) else { return nil }
            case .close where seenNumber: return nil
            default: break
            }
        }
        var hour = time.first ?? 0
        let minute = time.dropFirst().first ?? 0, second = time.dropFirst(2).first ?? 0
        let ms = time.dropFirst(3).first ?? 0
        if let meridiem {
            guard hour <= 12 else { return nil }
            hour = hour % 12 + meridiem
        }
        guard hour <= 24, minute < 60, second < 60, ms < 1000,
              hour < 24 || (minute == 0 && second == 0 && ms == 0) else { return nil }
        guard zone.hours == nil || zone.seconds != nil else { return nil }
        return fields.instant(iso: false, time: ((hour * 60 + minute) * 60 + second) * 1000 + ms, offset: zone.seconds)
    }

    private struct DateDigits: Equatable {
        let width: Int
        let value: Int
        let milliseconds: Int
    }

    private enum DateToken: Equatable {
        case digits(DateDigits), word(String), plus, minus, dot, colon, close, space, other, end
    }

    /// UTF-16 tokens with one token of lookahead: a run of digits is one number, a run of units from
    /// "A" up is one word (its first four letters, lower-cased).
    private struct DateScanner {
        private var rest: ArraySlice<UInt16>
        private(set) var peek: DateToken = .end

        init(_ input: ArraySlice<UInt16>) {
            rest = input
            peek = read()
        }

        mutating func pop() -> DateToken {
            let current = peek
            peek = read()
            return current
        }

        mutating func skip(_ token: DateToken) -> Bool {
            guard peek == token else { return false }
            _ = pop()
            return true
        }

        mutating func number(_ width: Int, in range: ClosedRange<Int> = 0...999_999_999) -> Int? {
            guard case let .digits(n) = peek, n.width == width, range.contains(n.value) else { return nil }
            _ = pop()
            return n.value
        }

        private func isSpace(_ c: UInt16) -> Bool {
            isJSWhitespace(c) && c != 0x0b && c != 0x2028 && c != 0x2029
        }

        private mutating func read() -> DateToken {
            guard let first = rest.first, first != 0 else { return .end }
            if (48...57).contains(first) {
                var width = 0, value = 0, significant = 0
                while let c = rest.first, (48...57).contains(c) {
                    rest = rest.dropFirst()
                    let digit = Int(c - 48)
                    if significant < 9 { value = value * 10 + digit }
                    if value > 0 { significant += 1 }
                    width += 1
                }
                var ms = value
                if width < 3 { ms *= width == 1 ? 100 : 10 }
                for _ in 3..<Swift.max(3, Swift.min(width, 9)) { ms /= 10 }
                return .digits(DateDigits(width: width, value: value, milliseconds: ms))
            }
            if first >= 65 && !isSpace(first) {
                var word: [UInt8] = []
                while let c = rest.first, c >= 65 && !isSpace(c) {
                    if word.count < 4 { word.append(c <= 127 ? UInt8(c) | 32 : 127) }
                    rest = rest.dropFirst()
                }
                return .word(String(decoding: word, as: UTF8.self))
            }
            rest = rest.dropFirst()
            switch first {
            case 40:
                var depth = 1
                while depth > 0, let c = rest.first, c != 0 {
                    rest = rest.dropFirst()
                    if c == 40 { depth += 1 }
                    if c == 41 { depth -= 1 }
                }
                return .other
            case 41: return .close
            case 43: return .plus
            case 45: return .minus
            case 46: return .dot
            case 58: return .colon
            default: return isSpace(first) ? .space : .other
            }
        }
    }

    /// Proleptic Gregorian dates, including year zero, as JavaScript's Date computes them.
    private struct CivilDate {
        let year: Int
        let month: Int
        let date: Int

        static func days(year: Int, month: Int, date: Int) -> Int {
            let y = month <= 2 ? year - 1 : year
            let era = floorDiv(y, 400)
            let yoe = y - era * 400
            let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + date - 1
            return era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
        }

        init(day: Int) {
            let shifted = day + 719_468
            let era = floorDiv(shifted, 146_097)
            let doe = shifted - era * 146_097
            let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
            let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
            let marchMonth = (5 * doy + 2) / 153
            date = doy - (153 * marchMonth + 2) / 5 + 1
            month = marchMonth + (marchMonth < 10 ? 3 : -9)
            year = era * 400 + yoe + (month <= 2 ? 1 : 0)
        }

        var iso: String {
            func padded(_ value: Int, _ width: Int) -> String {
                let digits = String(value)
                return String(repeating: "0", count: Swift.max(0, width - digits.count)) + digits
            }
            let y = (0...9999).contains(year) ? padded(year, 4) : (year < 0 ? "-" : "+") + padded(abs(year), 6)
            return y + "-" + padded(month, 2) + "-" + padded(date, 2)
        }
    }

    private static func floorMod(_ n: Int, _ divisor: Int) -> Int {
        let remainder = n % divisor
        return remainder < 0 ? remainder + divisor : remainder
    }

    private static func floorDiv(_ n: Int, _ divisor: Int) -> Int {
        (n - floorMod(n, divisor)) / divisor
    }
}
