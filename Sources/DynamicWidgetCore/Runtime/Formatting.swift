import Foundation

/// `@Format` and `@FormatDate`, ported from OpenUI's intelligent-ui-swift library
/// (Functions/TextFunctions.swift, DateFunctions.swift, CivilDate.swift and DateParser.swift). The one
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

    /// A "YYYY-MM-DD" calendar date (formatted in UTC, so its day never shifts), an ISO date-time or
    /// a timestamp in milliseconds (both formatted in `timeZone`). `iso` is the "YYYY-MM-DD" day.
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
            guard let milliseconds = isoMilliseconds(text, zone: zone) else {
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

    /// Exactly "YYYY-MM-DD" after trimming white space.
    private static func plainDate(_ text: String) -> (Int, Int, Int)? {
        var scanner = Scanner(text.trimmingCharacters(in: .whitespacesAndNewlines))
        guard scanner.units.count == 10, let y = scanner.digits(4), scanner.skip("-"), let m = scanner.digits(2),
              scanner.skip("-"), let d = scanner.digits(2), scanner.atEnd else { return nil }
        return (y, m, d)
    }

    /// An ISO date or date-time as `new Date(text)` reads it: `YYYY`, `±YYYYYY`, then optional `-MM` and
    /// `-DD`, then optional `THH:mm[:ss[.sss]]` and `Z`, `±HH:mm` or `±HHmm`. A date alone is UTC; a
    /// date-time without an offset is wall time in `zone`.
    private static func isoMilliseconds(_ text: String, zone: TimeZone) -> Int? {
        var scanner = Scanner(text)
        var parts: [Int] = []
        if let sign = scanner.sign() {
            guard let year = scanner.digits(6), year != 0 || sign > 0 else { return nil }
            parts.append(sign * year)
        } else {
            guard let year = scanner.digits(4) else { return nil }
            parts.append(year)
        }
        if scanner.skip("-") {
            guard let month = scanner.digits(2, in: 1...12) else { return nil }
            parts.append(month)
            if scanner.skip("-") {
                guard let date = scanner.digits(2, in: 1...31) else { return nil }
                parts.append(date)
            }
        }
        var time = 0
        var offsetSeconds: Int? = 0
        if scanner.skipWord("t") {
            guard let h = scanner.digits(2, in: 0...24), scanner.skip(":"),
                  let m = scanner.digits(2, in: 0...(h == 24 ? 0 : 59)) else { return nil }
            var s = 0, ms = 0
            if scanner.skip(":") {
                guard let second = scanner.digits(2, in: 0...(h == 24 ? 0 : 59)) else { return nil }
                s = second
                if scanner.skip(".") {
                    guard let fraction = scanner.fraction(), h < 24 || fraction.allZero else { return nil }
                    ms = fraction.milliseconds
                }
            }
            offsetSeconds = nil
            if scanner.skipWord("z") {
                offsetSeconds = 0
            } else if let sign = scanner.sign() {
                let hours: Int, minutes: Int
                if let hhmm = scanner.digits(4) {
                    hours = hhmm / 100
                    minutes = hhmm % 100
                } else {
                    guard let hh = scanner.digits(2), scanner.skip(":"), let mm = scanner.digits(2) else { return nil }
                    hours = hh
                    minutes = mm
                }
                guard hours < 24, minutes < 60 else { return nil }
                offsetSeconds = sign * (hours * 60 + minutes) * 60
            }
            time = ((h * 60 + m) * 60 + s) * 1000 + ms
        }
        guard scanner.atEnd, (-272_000...276_000).contains(parts[0]) else { return nil }
        let wall = CivilDate.days(year: parts[0], month: parts.count > 1 ? parts[1] : 1,
                                  date: parts.count > 2 ? parts[2] : 1) * millisecondsPerDay + time
        if let offsetSeconds { return clip(Double(wall - offsetSeconds * 1000)) }
        guard abs(wall) <= dayLimit * millisecondsPerDay + millisecondsPerDay else { return nil }
        // At gaps and overlaps Date takes the offset before the transition.
        let before = offset(zone, at: wall - millisecondsPerDay)
        let candidate = offset(zone, at: wall - before)
        return clip(Double(wall - (offset(zone, at: wall - candidate) == candidate ? candidate : before)))
    }

    /// UTF-16 tokens as JavaScript's date parser reads them: a run of digits is one number, and a run
    /// of units from "A" up is one word.
    private struct Scanner {
        let units: [UInt16]
        private var index = 0

        init(_ text: String) { units = Array(text.utf16) }

        var atEnd: Bool { index == units.count || units[index] == 0 }

        private func isDigit(_ i: Int) -> Bool { i < units.count && (48...57).contains(units[i]) }

        private func runEnd() -> Int {
            var end = index
            while isDigit(end) { end += 1 }
            return end
        }

        /// A number of exactly `width` digits.
        mutating func digits(_ width: Int, in range: ClosedRange<Int> = 0...Int.max) -> Int? {
            let end = runEnd()
            guard end - index == width else { return nil }
            let value = units[index..<end].reduce(0) { $0 * 10 + Int($1 - 48) }
            guard range.contains(value) else { return nil }
            index = end
            return value
        }

        /// Fraction digits: their first three as milliseconds, and whether all are zero.
        mutating func fraction() -> (milliseconds: Int, allZero: Bool)? {
            let end = runEnd()
            guard end > index else { return nil }
            let run = units[index..<end].map { Int($0 - 48) }
            index = end
            let first = (run + [0, 0]).prefix(3)
            return (first.reduce(0) { $0 * 10 + $1 }, run.allSatisfy { $0 == 0 })
        }

        mutating func skip(_ character: Unicode.Scalar) -> Bool {
            guard index < units.count, units[index] == UInt16(character.value) else { return false }
            index += 1
            return true
        }

        /// A one-letter word, either case.
        mutating func skipWord(_ letter: Unicode.Scalar) -> Bool {
            guard index < units.count, units[index] | 32 == UInt16(letter.value),
                  index + 1 == units.count || units[index + 1] < 65 else { return false }
            index += 1
            return true
        }

        mutating func sign() -> Int? {
            if skip("+") { return 1 }
            return skip("-") ? -1 : nil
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

    private static func floorDiv(_ n: Int, _ divisor: Int) -> Int {
        let remainder = n % divisor
        return (n - (remainder < 0 ? remainder + divisor : remainder)) / divisor
    }
}
