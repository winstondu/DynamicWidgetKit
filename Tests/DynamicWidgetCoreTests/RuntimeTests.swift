import Foundation
import Testing
@testable import DynamicWidgetCore

@Suite struct RuntimeTests {
    // MARK: Components

    @Test func everyComponentResolvesToItsNode() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $count = 7
            button = Button(Icon("plus"), @Set($count, $count + 1), {tint: "tint"}, "Add")
            row = Row([Text("Hello"), Time(1800000, "timer"), Progress(1.5), button, Spacer(4), Divider()], 2, "baseline")
            col = Col([Text("a")], 1.5, "end")
            layers = Layers([Text("b"), Icon("star")], "center")
            root = Widget([row, col, layers, Spacer()], 0.5, "center", {background: "#000000"})
            """))
        let root = try runtime.render(state: [:], family: .small)
        var expectedStyle = WidgetStyle()
        expectedStyle.background = .rgba(red: 0, green: 0, blue: 0, alpha: 1)
        guard case .stack(.col, 2, .center, let children) = root.kind else { Issue.record("root"); return }
        #expect(root.style == expectedStyle)
        #expect(children.count == 4)
        #expect(children[1] == WidgetNode(.stack(.col, gap: 6, alignment: .end, children: [WidgetNode(.text("a"))])))
        #expect(children[2] == WidgetNode(.stack(.layers, gap: nil, alignment: .center,
                                                 children: [WidgetNode(.text("b")), WidgetNode(.icon("star"))])))
        #expect(children[3].kind == .spacer(minLength: nil))
        guard case .stack(.row, 8, .baseline, let items) = children[0].kind else { Issue.record("row"); return }
        var tint = WidgetStyle()
        tint.tint = .tint
        #expect(items == [
            WidgetNode(.text("Hello")),
            WidgetNode(.time(Date(timeIntervalSince1970: 1800), .timer)),
            WidgetNode(.progress(1)),
            WidgetNode(.button(actionID: "button", isEnabled: true, label: "Add", content: WidgetNode(.icon("plus"))),
                       style: tint),
            WidgetNode(.spacer(minLength: 4)),
            WidgetNode(.divider)
        ])
        #expect(runtime.defaults == ["count": 7])
    }

    /// Widget and Col start, Row centres (OpenUI's Row default), Layers start; Time is relative.
    @Test func defaultAlignments() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            root = Widget([Col([Time(0)]), Row([]), Layers([])])
            """))
        let root = try runtime.render(state: [:], family: .medium)
        #expect(root.kind == .stack(.col, gap: nil, alignment: .start, children: [
            WidgetNode(.stack(.col, gap: nil, alignment: .start, children: [
                WidgetNode(.time(Date(timeIntervalSince1970: 0), .relative))
            ])),
            WidgetNode(.stack(.row, gap: nil, alignment: .center, children: [])),
            WidgetNode(.stack(.layers, gap: nil, alignment: .start, children: []))
        ]))
    }

    @Test func everyAlignResolves() throws {
        for (name, alignment) in [("start", WidgetNode.StackAlignment.start), ("center", .center), ("end", .end),
                                  ("baseline", .baseline)] {
            let runtime = try WidgetRuntime(program: testProgram(layout: """
                root = Widget([Row([], 0, "\(name)"), Col([], 0, "\(name)"), Layers([], "\(name)")], 0, "\(name)")
                """))
            let root = try runtime.render(state: [:], family: .small)
            #expect(root.kind == .stack(.col, gap: 0, alignment: alignment, children: [
                WidgetNode(.stack(.row, gap: 0, alignment: alignment, children: [])),
                WidgetNode(.stack(.col, gap: 0, alignment: alignment, children: [])),
                WidgetNode(.stack(.layers, gap: nil, alignment: alignment, children: []))
            ]), "\(name)")
        }
    }

    @Test func gapCountsFourPointSteps() throws {
        for (steps, points) in [("0", 0.0), ("1", 4), ("2.5", 10), ("0.25", 1), ("-3", 0)] {
            let runtime = try WidgetRuntime(program: testProgram(layout: "root = Widget([Row([], \(steps)), Col([], \(steps))], \(steps))"))
            let root = try runtime.render(state: [:], family: .small)
            #expect(root.kind == .stack(.col, gap: points, alignment: .start, children: [
                WidgetNode(.stack(.row, gap: points, alignment: .center, children: [])),
                WidgetNode(.stack(.col, gap: points, alignment: .start, children: []))
            ]), "\(steps)")
        }
    }

    @Test func nestedEachAndNullChildrenFlattenInOrder() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $items = [{"t":"a"},{"t":"b"}]
            root = Widget([Text("h"), @Each($items, "i", Text(i.t)), $family == "small" ? Text("s") : null,
                           Col([Text("x"), @Each($items, "i", @Each($items, "j", Text(i.t + j.t)))])])
            """))
        #expect(try runtime.render(state: [:], family: .small).texts == ["h", "a", "b", "s", "x", "aa", "ab", "ba", "bb"])
        #expect(try runtime.render(state: [:], family: .large).texts == ["h", "a", "b", "x", "aa", "ab", "ba", "bb"])
    }

    @Test func stringConcatenationCoercesNumbers() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $passport = true
            $charger = true
            $wallet = false
            packed = ($passport ? 1 : 0) + ($charger ? 1 : 0) + ($wallet ? 1 : 0)
            root = Widget([Text(packed + " of 3 packed")])
            """))
        #expect(try runtime.render(state: [:], family: .small).texts == ["2 of 3 packed"])
    }

    @Test func familyAndNowAreInjected() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            root = Widget($family == "small" ? [Text("Small")] : [Text("Other"), Time($now), Time($now - 60000), Text("" + $now)])
            """))
        #expect(runtime.defaults.isEmpty)
        #expect(try runtime.render(state: [:], family: .small).texts == ["Small"])
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let large = try runtime.render(state: [:], family: .large, now: now)
        // $now is Unix milliseconds, and so is Time's `at`.
        #expect(large.descendants.contains(WidgetNode(.time(now, .relative))))
        #expect(large.descendants.contains(WidgetNode(.time(now.addingTimeInterval(-60), .relative))))
        #expect(large.texts == ["Other", "1700000000000"])
    }

    @Test func familiesOutsideTheManifestAreRejected() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: "root = Widget([])", families: [.small]))
        #expect(throws: WidgetError.unsupportedProgram("family medium")) {
            try runtime.render(state: [:], family: .medium)
        }
    }

    @Test func timeOutsideTheDateRangeIsInvalid() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: "$at = 0\nroot = Widget([Time($at)])"))
        let limit = Date.distantFuture.timeIntervalSince1970 * 1000
        for at in [1e300, -1e300, limit + 1000] {
            #expect(invalidLayoutReason { try runtime.render(state: ["at": .number(at)], family: .small) } == "Time: invalid at")
        }
        #expect(try runtime.render(state: ["at": .number(limit)], family: .small)
            .descendants.contains(WidgetNode(.time(.distantFuture, .relative))))
        #expect(try runtime.render(state: ["at": 1500], family: .small)
            .descendants.contains(WidgetNode(.time(Date(timeIntervalSince1970: 1.5), .relative))))
        #expect(invalidLayoutReason {
            try WidgetRuntime(program: testProgram(layout: "$at = 0\nroot = Widget([Time($at)])", state: ["at": 1e300]))
        } == "Time: invalid at")
    }

    @Test func invalidTreesAreRejected() {
        let layouts = [
            "root = Col([])": "Col: not a Widget root",
            "root = Widget([Widget([])])": "Widget: unsupported component",
            "root = Widget([\"text\"])": "Widget: invalid children",
            "$v = 0\nroot = Widget([Progress($v, {width: $v + 1, height: \"x\"})])": "Progress: invalid style.height"
        ]
        for (layout, reason) in layouts {
            #expect(invalidLayoutReason { try WidgetRuntime(program: testProgram(layout: layout)) } == reason, "\(layout)")
        }
        #expect(invalidLayoutReason { try WidgetRuntime(program: testProgram(layout: "root = Widget([Text(")) } != nil)
        #expect(invalidLayoutReason { try WidgetRuntime(program: testProgram(layout: "root = Widget([missing])")) } != nil)
        // OpenUILang's own schema check catches a mistyped prop.
        for layout in ["root = Widget([Progress(0.5, \"big\")])", "$on = 3\nroot = Widget([Button(\"Go\", @Set($on, 2), {}, \"Go\", $on)])"] {
            #expect(invalidLayoutReason { try WidgetRuntime(program: testProgram(layout: layout)) } != nil, "\(layout)")
        }
    }

    /// Version 3 names are unknown values like any other.
    @Test func versionThreeNamesAreRejected() {
        let layouts = [
            "root = Widget([Stack([Text(\"x\")])])",
            "root = Widget([Stack([Text(\"x\")], \"horizontal\")])",
            "root = Widget([], 0, \"leading\")",
            "root = Widget([Row([], 0, \"trailing\")])",
            "root = Widget([Row([], 0, \"stretch\")])",
            "root = Widget([Layers([], \"leading\")])",
            "root = Widget([Text(@FormatNumber(1))])",
            "root = Widget([Text(@FormatDate(0, \"yyyy\"))])"
        ]
        for layout in layouts {
            #expect(invalidLayoutReason { try WidgetRuntime(program: testProgram(layout: layout)) } != nil, "\(layout)")
        }
    }

    // MARK: Style

    @Test func everyStyleKeyResolves() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            s = {size: 18, weight: "bold", design: "rounded", color: "#FF000080", maxLines: 2, minScale: 0.5,
                 tabularNums: true, tracking: 1.5, textAlign: "center", padding: 1, paddingX: 1.5, paddingY: 2,
                 width: "100%", height: 20, minWidth: 10, minHeight: 12, align: "topStart",
                 background: "muted", radius: 6, opacity: 0.25, tint: "white", scheme: "dark"}
            root = Widget([Text("x", s)])
            """))
        var expected = WidgetStyle()
        expected.size = 18
        expected.weight = .bold
        expected.design = .rounded
        expected.color = .rgba(red: 1, green: 0, blue: 0, alpha: Double(0x80) / 255)
        expected.maxLines = 2
        expected.minScale = 0.5
        expected.tabularNums = true
        expected.tracking = 1.5
        expected.textAlign = .center
        expected.padding = 4
        expected.paddingX = 6
        expected.paddingY = 8
        expected.width = .fill
        expected.height = .points(20)
        expected.minWidth = 10
        expected.minHeight = 12
        expected.align = .topStart
        expected.background = .muted
        expected.radius = .points(6)
        expected.opacity = 0.25
        expected.tint = .rgba(red: 1, green: 1, blue: 1, alpha: 1)
        expected.scheme = .dark
        let text = try #require(try runtime.render(state: [:], family: .small).descendants.last)
        #expect(text == WidgetNode(.text("x"), style: expected))
    }

    /// Padding counts 4-point steps (negatives are 0); sizes, lengths, radius and Spacer stay points.
    @Test func paddingCountsStepsAndOtherLengthsArePoints() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            root = Widget([Text("x", {padding: 0.5, paddingX: -2, paddingY: 3, size: 3, tracking: 3, width: 3,
                                      height: "100%", minWidth: 3, minHeight: 3, radius: "full"}), Spacer(3)])
            """))
        let nodes = try runtime.render(state: [:], family: .small).descendants
        var expected = WidgetStyle()
        expected.padding = 2
        expected.paddingX = 0
        expected.paddingY = 12
        expected.size = 3
        expected.tracking = 3
        expected.width = .points(3)
        expected.height = .fill
        expected.minWidth = 3
        expected.minHeight = 3
        expected.radius = .full
        #expect(nodes.dropFirst().first == WidgetNode(.text("x"), style: expected))
        #expect(nodes.last == WidgetNode(.spacer(minLength: 3)))
    }

    @Test func everyEnumeratedStyleValueResolves() throws {
        func style(_ key: String, _ value: String) throws -> WidgetStyle {
            let runtime = try WidgetRuntime(program: testProgram(layout: "root = Widget([Text(\"x\", {\(key): \"\(value)\"})])"))
            return try #require(try runtime.render(state: [:], family: .small).descendants.last).style
        }
        for weight in ["light", "normal", "medium", "semibold", "bold", "heavy"] {
            #expect(try style("weight", weight).weight?.rawValue == weight)
        }
        for align in ["start", "center", "end"] {
            #expect(try style("textAlign", align).textAlign?.rawValue == align)
        }
        for align in ["topStart", "top", "topEnd", "start", "center", "end", "bottomStart", "bottom", "bottomEnd"] {
            #expect(try style("align", align).align?.rawValue == align)
        }
        let colors: [(String, WidgetColor)] = [
            ("ink", .ink), ("muted", .muted), ("faint", .faint), ("surface", .surface), ("tint", .tint),
            ("transparent", .transparent), ("white", .rgba(red: 1, green: 1, blue: 1, alpha: 1)),
            ("black", .rgba(red: 0, green: 0, blue: 0, alpha: 1)), ("#336699", .rgba(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)),
            ("#33669900", .rgba(red: 0.2, green: 0.4, blue: 0.6, alpha: 0))
        ]
        for (name, color) in colors {
            #expect(WidgetColor(name) == color, "\(name)")
            #expect(try style("color", name).color == color, "\(name)")
            #expect(try style("background", name).background == color, "\(name)")
            #expect(try style("tint", name).tint == color, "\(name)")
        }
    }

    @Test func styleVariablesAndFamilyTernaries() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $accent = "#00FF00"
            title = {size: $family == "small" ? 12 : 18, color: $family == "large" ? $accent : null, width: 40}
            root = Widget([Text("x", title)])
            """))
        func style(_ family: WidgetProgram.Family) throws -> WidgetStyle? {
            try runtime.render(state: [:], family: family).descendants.last?.style
        }
        var small = WidgetStyle()
        small.size = 12
        small.width = .points(40)
        #expect(try style(.small) == small)
        var large = small
        large.size = 18
        large.color = .rgba(red: 0, green: 1, blue: 0, alpha: 1)
        #expect(try style(.large) == large)
    }

    @Test func invalidStylesAreRejected() {
        let styles = [
            "{font: 12}": "Text: unknown style.font",
            "{size: \"big\"}": "Text: invalid style.size",
            "{color: \"#FFF\"}": "Text: invalid style.color",
            "{background: \"red\"}": "Text: invalid style.background",
            "{weight: \"huge\"}": "Text: invalid style.weight",
            "{width: \"half\"}": "Text: invalid style.width",
            "{width: \"50%\"}": "Text: invalid style.width",
            "{radius: \"pill\"}": "Text: invalid style.radius",
            "{padding: \"2\"}": "Text: invalid style.padding",
            "{maxLines: 1.5}": "Text: invalid style.maxLines",
            "{tabularNums: 1}": "Text: invalid style.tabularNums",
            // Version 3 names.
            "{lines: 1}": "Text: unknown style.lines",
            "{monoDigits: true}": "Text: unknown style.monoDigits",
            "{weight: \"regular\"}": "Text: invalid style.weight",
            "{textAlign: \"leading\"}": "Text: invalid style.textAlign",
            "{textAlign: \"trailing\"}": "Text: invalid style.textAlign",
            "{align: \"topLeading\"}": "Text: invalid style.align",
            "{align: \"bottomTrailing\"}": "Text: invalid style.align",
            "{align: \"leading\"}": "Text: invalid style.align",
            "{width: \"fill\"}": "Text: invalid style.width",
            "{height: \"fill\"}": "Text: invalid style.height",
            "{color: \"primary\"}": "Text: invalid style.color",
            "{color: \"secondary\"}": "Text: invalid style.color",
            "{color: \"tertiary\"}": "Text: invalid style.color",
            "{background: \"quaternary\"}": "Text: invalid style.background",
            "{tint: \"clear\"}": "Text: invalid style.tint"
        ]
        for (style, reason) in styles {
            #expect(invalidLayoutReason {
                try WidgetRuntime(program: testProgram(layout: "root = Widget([Text(\"x\", \(style))])"))
            } == reason, "\(style)")
        }
        for name in ["primary", "secondary", "tertiary", "quaternary", "clear"] {
            #expect(WidgetColor(name) == nil, "\(name)")
        }
    }

    // MARK: Formatting functions

    private static let enUS = Locale(identifier: "en_US")
    private static let utc = TimeZone(identifier: "UTC")!
    private static let losAngeles = TimeZone(identifier: "America/Los_Angeles")!

    private func format(_ value: Double, _ kind: Formatting.Kind? = nil, _ decimals: Double? = nil,
                        _ currency: String? = nil, locale: Locale = Self.enUS) throws -> String {
        try Formatting.format(value, kind: kind, decimals: decimals, currency: currency, locale: locale)
    }

    @Test func formatNumberCapsDecimalsAtTwo() throws {
        #expect(try format(12345.678) == "12,345.68")
        #expect(try format(12345.678, .number) == "12,345.68")
        #expect(try format(600) == "600")
        #expect(try format(0.5) == "0.5")
        #expect(try format(12345.678, .number, 0) == "12,346")
        #expect(try format(2.5, .number, 0) == "3")
        #expect(try format(-2.5, .number, 0) == "-3")
        #expect(try format(1.005) == "1.01")
        // decimals is clamped to 0...10 and truncated.
        #expect(try format(1.123456789012, .number, 20) == "1.123456789")
        #expect(try format(1.75, .number, -1) == "2")
        #expect(try format(1.789, .number, 1.9) == "1.8")
    }

    @Test func formatCurrencyPadsToTwoDecimals() throws {
        #expect(try format(12345.678, .currency) == "$12,345.68")
        #expect(try format(600, .currency) == "$600.00")
        #expect(try format(-5, .currency) == "-$5.00")
        #expect(try format(12345.678, .currency, 0) == "$12,346")
        #expect(try format(5, .currency, nil, "EUR") == "€5.00")
        #expect(try format(5, .currency, nil, "eur") == "€5.00")
        // Not three ASCII letters: USD.
        #expect(try format(5, .currency, nil, "dollars") == "$5.00")
        #expect(try format(5, .currency, nil, "E1R") == "$5.00")
    }

    @Test func formatPercentAppendsWithoutScaling() throws {
        #expect(try format(45, .percent) == "45%")
        #expect(try format(45.25, .percent) == "45.3%")
        #expect(try format(45.25, .percent, 2) == "45.25%")
        #expect(try format(0.5, .percent, 0) == "1%")
        // currency applies to currency and compact only.
        #expect(try format(45, .percent, nil, "EUR") == "45%")
    }

    @Test func formatCompactAbbreviatesWithOneDecimal() throws {
        #expect(try format(999, .compact) == "999")
        #expect(try format(1234, .compact) == "1.2K")
        #expect(try format(1_234_567, .compact) == "1.2M")
        #expect(try format(1_250_000_000, .compact, 2) == "1.25B")
        #expect(try format(999_999, .compact) == "1M")
        #expect(try format(1_234_567, .compact, nil, "USD") == "$1.2M")
        #expect(try format(1_234_567, .compact, nil, "") == "1.2M")
    }

    @Test func formatUsesTheGivenLocaleAndRejectsNonFiniteValues() throws {
        let german = Locale(identifier: "de_DE")
        #expect(try format(12345.678, locale: german) == "12.345,68")
        #expect(try format(5, .currency, nil, "EUR", locale: german) == "5,00\u{a0}€")
        for value in [Double.infinity, -.infinity, .nan] {
            #expect(invalidLayoutReason { try format(value) } == "value is not a finite number")
        }
    }

    private func formatDate(_ date: Formatting.DateInput, _ style: Formatting.DateStyle? = nil,
                            zone: TimeZone = Self.utc) throws -> String {
        try Formatting.formatDate(date, style: style, locale: Self.enUS, timeZone: zone)
    }

    /// 2026-10-09T21:30:00Z, a Friday.
    private static let friday = 1_791_581_400_000.0

    @Test func formatDateEveryStyleOfATimestamp() throws {
        let expected: [(Formatting.DateStyle?, String)] = [
            (nil, "Oct 9, 2026"), (.date, "Oct 9, 2026"), (.short, "Oct 9"), (.long, "Friday, October 9, 2026"),
            (.weekday, "Fri"), (.month, "Oct 2026"), (.time, "9:30\u{202f}PM"), (.datetime, "Oct 9 at 9:30\u{202f}PM"),
            (.iso, "2026-10-09")
        ]
        for (style, text) in expected {
            #expect(try formatDate(.number(Self.friday), style) == text, "\(String(describing: style))")
            #expect(try formatDate(.text("2026-10-09T21:30:00Z"), style) == text, "\(String(describing: style))")
        }
        // A timestamp is read in the time zone: 02:00 UTC is the evening before in Los Angeles.
        let early = 1_791_511_200_000.0
        #expect(try formatDate(.number(early), .iso, zone: Self.losAngeles) == "2026-10-08")
        #expect(try formatDate(.number(early), .datetime, zone: Self.losAngeles) == "Oct 8 at 7:00\u{202f}PM")
        #expect(try formatDate(.number(early), .iso) == "2026-10-09")
        // Milliseconds are truncated like ECMAScript's TimeClip.
        #expect(try formatDate(.number(Self.friday + 0.9), .time) == "9:30\u{202f}PM")
    }

    @Test func formatDateEveryStyleOfACalendarDate() throws {
        let expected: [(Formatting.DateStyle?, String)] = [
            (nil, "Oct 9, 2026"), (.date, "Oct 9, 2026"), (.short, "Oct 9"), (.long, "Friday, October 9, 2026"),
            (.weekday, "Fri"), (.month, "Oct 2026"), (.time, "12:00\u{202f}AM"), (.datetime, "Oct 9 at 12:00\u{202f}AM"),
            (.iso, "2026-10-09")
        ]
        for (style, text) in expected {
            // A calendar date has no zone: its day is the same everywhere.
            #expect(try formatDate(.text("2026-10-09"), style) == text, "\(String(describing: style))")
            #expect(try formatDate(.text(" 2026-10-09 "), style, zone: Self.losAngeles) == text, "\(String(describing: style))")
        }
        // Date.UTC reads two-digit years as 19xx.
        #expect(try formatDate(.text("0050-03-01"), .iso) == "1950-03-01")
        #expect(try formatDate(.text("2024-02-29"), .long) == "Thursday, February 29, 2024")
    }

    @Test func formatDateReadsISODateTimes() throws {
        let losAngeles = Self.losAngeles
        // An offset or Z fixes the instant; without one the time is wall time in the zone.
        #expect(try formatDate(.text("2026-10-09T23:30:00.000+02:00"), .datetime) == "Oct 9 at 9:30\u{202f}PM")
        #expect(try formatDate(.text("2026-10-09T19:30-0200"), .datetime) == "Oct 9 at 9:30\u{202f}PM")
        #expect(try formatDate(.text("2026-10-09t21:30z"), .datetime) == "Oct 9 at 9:30\u{202f}PM")
        #expect(try formatDate(.text("2026-10-09T21:30"), .datetime, zone: losAngeles) == "Oct 9 at 9:30\u{202f}PM")
        #expect(try formatDate(.text("2026-10-09T21:30:15.5"), .time, zone: losAngeles) == "9:30\u{202f}PM")
        #expect(try formatDate(.text("2026-10-09T24:00Z"), .iso) == "2026-10-10")
        // A date without a day, or with a sign and six digits, is UTC midnight.
        #expect(try formatDate(.text("2026-10"), .date) == "Oct 1, 2026")
        #expect(try formatDate(.text("2026"), .date) == "Jan 1, 2026")
        #expect(try formatDate(.text("+002026-10-09T21:30Z"), .iso) == "2026-10-09")
        #expect(try formatDate(.text("2026-10"), .iso, zone: losAngeles) == "2026-09-30")
    }

    /// OpenUI's DateParser reads the legacy English grammar of JavaScript's `Date` too.
    @Test func formatDateReadsEnglishDates() throws {
        let losAngeles = Self.losAngeles
        for text in ["Oct 9, 2026", "October 9 2026", "10/9/2026", "9 Oct 2026", "Fri Oct 09 2026"] {
            #expect(try formatDate(.text(text), .iso, zone: losAngeles) == "2026-10-09", "\(text)")
        }
        #expect(try formatDate(.text("10/9/2026 9:30 PM"), .datetime, zone: losAngeles) == "Oct 9 at 9:30\u{202f}PM")
        #expect(try formatDate(.text("2026-10-09 21:30"), .datetime, zone: losAngeles) == "Oct 9 at 9:30\u{202f}PM")
        #expect(try formatDate(.text("Oct 9, 2026 21:30 GMT"), .datetime) == "Oct 9 at 9:30\u{202f}PM")
        #expect(try formatDate(.text("Oct 9, 2026 14:30 PDT"), .datetime) == "Oct 9 at 9:30\u{202f}PM")
        // Two-digit legacy years below 50 are 20xx.
        #expect(try formatDate(.text("10/9/26"), .iso) == "2026-10-09")
        // A date that is not quite ISO falls back to the legacy grammar.
        #expect(try formatDate(.text("2026-1-09"), .iso) == "2026-01-09")
        for text in ["Oct 9, 2026 13:00 PM", "Oct 32, 2026", "Oct 9, 2026 25:00"] {
            #expect(invalidLayoutReason { try formatDate(.text(text)) } == "invalid date \"\(text)\"", "\(text)")
        }
    }

    @Test func formatDateRejectsInvalidDates() {
        let texts = ["", "soon", "2026-02-30", "2026-13-01", "2026-00-10", "2026-10-09T", "2026-10-09T25:00Z",
                     "2026-10-09T24:30Z", "2026-10-09T24:00:00.5Z", "2026-10-09T21:60Z", "2026-10-09T21:30+24:00",
                     "2026-10-09T21:30Zulu", "-000000-01-01T00:00Z", "999999-01-01"]
        for text in texts {
            #expect(invalidLayoutReason { try formatDate(.text(text)) } == "invalid date \"\(text)\"", "\(text)")
        }
        let numbers: [(Double, String)] = [(8.64e15 + 1, "8640000000000001"), (-8.64e15 - 1, "-8640000000000001"),
                                           (.infinity, "Infinity"), (.nan, "NaN")]
        for (number, text) in numbers {
            #expect(invalidLayoutReason { try formatDate(.number(number)) } == "invalid date \"\(text)\"", "\(number)")
        }
        #expect(throws: Never.self) { try formatDate(.number(8.64e15), .date) }
        // The last representable instant is out of the calendar days' range in a zone west of UTC.
        #expect(invalidLayoutReason { try formatDate(.number(-8.64e15), .iso, zone: Self.losAngeles) } == "Invalid Date")
    }

    /// The functions run in layouts with the device's locale and time zone.
    @Test func formatFunctionsRunInLayouts() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $value = 1234567.891
            $at = \(Self.friday)
            root = Widget([Text(@Format($value)), Text(@Format($value, "currency", 0, "EUR")), Text(@Format(45, "percent")),
                           Text(@Format($value, "compact")), Text(@FormatDate("2026-10-09", "iso")), Text(@FormatDate($at, "long")),
                           Text(@FormatDate($now, "iso"))])
            """))
        let now = Date(timeIntervalSince1970: Self.friday / 1000)
        let texts = try runtime.render(state: [:], family: .small, now: now).texts
        #expect(texts[0] == (try Formatting.format(1234567.891, kind: nil, decimals: nil, currency: nil, locale: .current)))
        #expect(texts[0].filter(\.isNumber) == "123456789")
        #expect(texts[1].filter(\.isNumber) == "1234568")
        #expect(texts[2].filter(\.isNumber) == "45")
        #expect(texts[3] == (try Formatting.format(1234567.891, kind: .compact, decimals: nil, currency: nil, locale: .current)))
        #expect(texts[4] == "2026-10-09")
        #expect(texts[5] == (try Formatting.formatDate(.number(Self.friday), style: .long, locale: .current, timeZone: .current)))
        #expect(texts[6] == (try Formatting.formatDate(.number(Self.friday), style: .iso, locale: .current, timeZone: .current)))
        // A thrown function and an argument outside the signature are both invalid layouts.
        let invalid = [
            "root = Widget([Text(@FormatDate(\"soon\"))])": "Evaluating prop \"text\" on Text failed: @FormatDate threw: invalid date \"soon\"",
            "root = Widget([Text(@FormatDate(9000000000000000))])":
                "Evaluating prop \"text\" on Text failed: @FormatDate threw: invalid date \"9000000000000000\"",
            "root = Widget([Text(@FormatDate(\"2026-10-09\", \"yyyy\"))])":
                #"field "/style" expects one of ["date", "short", "long", "weekday", "month", "time", "datetime", "iso"] but got "yyyy""#,
            "root = Widget([Text(@Format(1, \"money\"))])":
                #"field "/kind" expects one of ["number", "currency", "percent", "compact"] but got "money""#,
            "root = Widget([Text(@Format(\"1\"))])": #"field "/value" expects number but got string"#
        ]
        for (layout, reason) in invalid {
            #expect(invalidLayoutReason { try WidgetRuntime(program: testProgram(layout: layout)) } == reason, "\(layout)")
        }
    }

    // MARK: State

    @Test func reservedVariablesCannotBeDeclaredOrWritten() {
        #expect(throws: WidgetError.invalidState) {
            try WidgetRuntime(program: testProgram(layout: "$family = \"small\"\nroot = Widget([])"))
        }
        #expect(throws: WidgetError.invalidState) {
            try WidgetRuntime(program: testProgram(layout: "$now = 1\nroot = Widget([])"))
        }
        #expect(throws: WidgetError.unknownAction) {
            try WidgetRuntime(program: testProgram(layout: "root = Widget([Button(\"Go\", @Set($family, \"large\"))])"))
        }
        #expect(throws: WidgetError.invalidState) {
            try WidgetRuntime(program: testProgram(layout: "root = Widget([])", state: ["family": "small"]))
        }
    }

    @Test func stateFileOverlaysLayoutDefaults() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $name = "a"
            $count = 0
            root = Widget([Text($name)])
            """, state: ["name": "b"]))
        #expect(runtime.defaults == ["name": "b", "count": 0])
        #expect(throws: WidgetError.invalidState) {
            try WidgetRuntime(program: testProgram(layout: "root = Widget([])", state: ["undeclared": 1]))
        }
    }

    @Test func adoptingStateMergesAndValidates() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $name = "a"
            $count = 0
            root = Widget([Text($name)])
            """))
        #expect(try runtime.state(adopting: ["count": 3]) == ["name": "a", "count": 3])
        #expect(throws: WidgetError.invalidState) { try runtime.state(adopting: ["other": 1]) }
        #expect(throws: WidgetError.invalidState) {
            try runtime.state(adopting: ["name": .string(String(repeating: "x", count: WidgetProgram.Limit.state))])
        }
        #expect(invalidLayoutReason { try runtime.state(adopting: ["name": 5]) } != nil)
        #expect(throws: WidgetError.invalidState) { try runtime.render(state: ["other": 1], family: .small) }
    }

    // MARK: Actions

    @Test func setAndResetRunWithoutScript() async throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $count = 41
            add = Button("Add", @Set($count, $count + 1))
            reset = Button("Reset", @Reset($count))
            root = Widget([add, reset])
            """, actions: "// No script."))
        #expect(try runtime.render(state: [:], family: .small).buttons.map(\.id) == ["add", "reset"])
        let added = try await runtime.perform("add", state: [:], family: .small) { _, _ in
            Issue.record("No script step")
            return [:]
        }
        #expect(added.state == ["count": 42])
        #expect(!added.ranScript)
        let reset = try await runtime.perform("reset", state: ["count": 50], family: .small) { _, state in state }
        #expect(reset.state == ["count": 41])
        #expect(runtime.scriptFunctions.isEmpty)
    }

    @Test func stepsRunInOrderAroundTheScript() async throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $count = 0
            $doubled = 0
            $flag = true
            run = Button("Run", Action([@Set($count, $count + 1), @Execute("add", {amount: 2}), @Set($doubled, $count * 2),
                                        @Reset($flag)]))
            root = Widget([run])
            """))
        #expect(runtime.scriptFunctions == ["add"])
        var calls: [ScriptCall] = []
        let result = try await runtime.perform("run", state: ["flag": false], family: .medium) { call, state in
            calls.append(call)
            #expect(state == ["count": 1, "doubled": 0, "flag": false])
            return ["count": 10]
        }
        #expect(calls == [ScriptCall(function: "add", arguments: ["amount": 2])])
        #expect(result.ranScript)
        #expect(result.state == ["count": 10, "doubled": 20, "flag": true])
    }

    @Test func executeWithoutArgumentsPassesAnEmptyObject() async throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: "$n = 0\nroot = Widget([Button(\"Go\", @Execute(\"go\"))])"))
        let id = try #require(try runtime.render(state: [:], family: .small).buttons.first?.id)
        var calls: [ScriptCall] = []
        _ = try await runtime.perform(id, state: [:], family: .small) { call, state in
            calls.append(call)
            return state
        }
        #expect(calls == [ScriptCall(function: "go")])
    }

    @Test func scriptResultsWithUndeclaredKeysAreInvalid() async throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: "$count = 0\nrun = Button(\"Run\", @Execute(\"add\"))\nroot = Widget([run])"))
        await #expect(throws: WidgetError.invalidState) {
            try await runtime.perform("run", state: [:], family: .small) { _, state in
                state.merging(["unknown": true]) { _, new in new }
            }
        }
        await #expect(throws: WidgetError.invalidState) {
            try await runtime.perform("run", state: [:], family: .small) { _, _ in
                ["count": .string(String(repeating: "x", count: WidgetProgram.Limit.state))]
            }
        }
    }

    @Test func unknownAndDisabledActionsThrow() async throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $count = 0
            $visible = true
            hide = Button("Hide", @Set($visible, false), {}, "Hide", $visible == false)
            off = Button("Off", @Set($count, 99), {}, "Off", true)
            wide = Button("Wide", @Set($count, 1), {}, "Wide", $family == "small")
            on = Button("On", @Set($count, 2), {}, "On", false)
            plain = Button("Plain", @Set($count, 3))
            root = Widget([hide, off, wide, on, plain])
            """))
        #expect(try runtime.render(state: [:], family: .small).buttons.map(\.isEnabled) == [true, false, false, true, true])
        #expect(try await runtime.perform("on", state: [:], family: .small) { _, state in state }.state["count"] == 2)
        let hidden = try await runtime.perform("hide", state: [:], family: .small) { _, state in state }
        #expect(hidden.state["visible"] == false)
        for (id, state, family) in [("hide", hidden.state, WidgetProgram.Family.small), ("off", [:], .small),
                                    ("wide", [:], .small), ("missing", [:], .small)] {
            await #expect(throws: WidgetError.unknownAction) {
                try await runtime.perform(id, state: state, family: family) { _, state in state }
            }
        }
        #expect(try await runtime.perform("wide", state: [:], family: .medium) { _, state in state }.state["count"] == 1)
    }

    @Test func unsupportedStepsAreRejected() {
        let layouts = [
            "$count = 0\nroot = Widget([Button(\"Go\", @OpenUrl(\"https://example.org\"))])",
            "$count = 0\nroot = Widget([Button(\"Go\", @Execute(\"not valid\"))])",
            "$count = 0\nroot = Widget([Button(\"Go\", Action([@Reset($count), @ToAssistant(\"hi\")]))])"
        ]
        for layout in layouts {
            #expect(throws: WidgetError.unknownAction, "\(layout)") { try WidgetRuntime(program: testProgram(layout: layout)) }
        }
    }

    @Test func buttonContentCanBeAStringOrAnElement() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $n = 0
            root = Widget([Button("Plain", @Set($n, 1)), Button(Row([Icon("star"), Text("Star")]), @Set($n, 2))])
            """))
        let buttons = try runtime.render(state: [:], family: .small).descendants.compactMap { node -> WidgetNode? in
            if case .button(_, _, _, let content) = node.kind { content } else { nil }
        }
        #expect(buttons.first == WidgetNode(.text("Plain")))
        #expect(buttons.last?.descendants.count == 3)
    }

    // MARK: Action IDs

    @Test func actionIDsUseStatementThenComponentIDs() async throws {
        let layouts: [(String, String)] = [
            ("$count = 0\nrefresh = Button(\"R\", @Set($count, $count + 1))\nroot = Widget([refresh])", "refresh"),
            ("$count = 0\nroot = Widget([Button(\"R\", @Set($count, $count + 1))])", "root.0"),
            ("$count = 0\nb = Button(\"R\", @Set($count, $count + 1))\nc = $family == \"small\" ? b : Text(\"x\")\nroot = Widget([c])", "b"),
            ("$count = 0\nb = Button(\"R\", @Set($count, $count + 1))\nc = $family == \"small\" ? Col([b]) : Text(\"x\")\nroot = Widget([c])", "b")
        ]
        for (layout, id) in layouts {
            let runtime = try WidgetRuntime(program: testProgram(layout: layout))
            #expect(try runtime.render(state: [:], family: .small).buttons.map(\.id) == [id], "\(layout)")
            #expect(try await runtime.perform(id, state: [:], family: .small) { _, state in state }.state == ["count": 1])
        }
    }

    @Test func repeatedButtonsGetNumberedIDs() async throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $count = 0
            b = Button("Run", @Set($count, $count + 1))
            root = Widget($family == "small" ? [b, b] : [Text("x")])
            """))
        #expect(try runtime.render(state: [:], family: .small).buttons.map(\.id) == ["b", "b#1"])
        #expect(try await runtime.perform("b#1", state: [:], family: .small) { _, state in state }.state == ["count": 1])
    }

    @Test func buttonsInsideEachSetTheirLoopItem() async throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $items = [{"name":"a"},{"name":"b"},{"name":"c"}]
            $selected = ""
            rows = @Each($items, "item", Button(item.name, @Set($selected, item.name)))
            root = Widget([Col(rows), Text($selected)])
            """))
        let ids = try runtime.render(state: [:], family: .small).buttons.map(\.id)
        #expect(ids.count == 3)
        #expect(ids.dropFirst() == ["\(ids[0])#1", "\(ids[0])#2"])
        let result = try await runtime.perform("\(ids[0])#1", state: [:], family: .small) { _, state in state }
        #expect(result.state["selected"] == "b")
        #expect(ids[0] == "rows.0")
    }

    // MARK: Script functions

    @Test func scriptFunctionsCoverRefreshAndEveryFamily() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $n = 0
            small = Button("S", @Execute("tap"))
            large = Button("L", Action([@Execute("load", {page: 1}), @Execute("tap")]))
            root = Widget($family == "large" ? [large] : [small])
            """, refresh: "update", families: [.small, .large]))
        #expect(runtime.scriptFunctions == ["tap", "load", "update"])
    }

    // MARK: Manifest

    @Test func manifestsOutsideTheContractAreRejected() {
        func program(_ change: (inout WidgetProgram) -> Void) -> WidgetProgram {
            var program = testProgram(layout: "root = Widget([])")
            change(&program)
            return program
        }
        let cases: [(String, WidgetProgram)] = [
            ("kit version", program { $0.kitVersion = 2 }),
            ("kit version", program { $0.kitVersion = 3 }),
            ("kit version", program { $0.kitVersion = WidgetProgram.kitVersion + 1 }),
            ("revision", program { $0.revision = 0 }),
            ("program key", program { $0.programKey = "" }),
            ("families", program { $0.families = [] }),
            ("families", program { $0.families = [.small, .small] }),
            ("permissions", program { $0.permissions = ["location", "location"] }),
            ("permissions", program { $0.permissions = ["not valid"] }),
            ("network", program { $0.network = ["Example.com"] }),
            ("network", program { $0.network = ["example..com"] }),
            ("network", program { $0.network = ["-a.com"] }),
            ("network", program { $0.network = ["a.com", "a.com"] }),
            ("network", program { $0.network = ["https://a.com"] }),
            ("refresh", program { $0.refresh = "1update" }),
            ("layout size", program { $0.files.layout += String(repeating: " ", count: WidgetProgram.Limit.layout) }),
            ("actions size", program { $0.files.actions = String(repeating: " ", count: WidgetProgram.Limit.actions + 1) }),
            ("state size", program { $0.files.state = ["x": .string(String(repeating: "x", count: WidgetProgram.Limit.state))] }),
            ("bundle size", program {
                $0.files.actions = String(repeating: " ", count: WidgetProgram.Limit.actions)
                $0.summary = String(repeating: " ", count: WidgetProgram.Limit.bundle - WidgetProgram.Limit.actions)
            })
        ]
        for (reason, program) in cases {
            #expect(throws: WidgetError.unsupportedProgram(reason), "\(reason)") { try WidgetRuntime(program: program) }
        }
        let valid = program {
            $0.permissions = ["location", "calendar"]
            $0.network = ["api.example.com", "a-1.io"]
            $0.refresh = "update"
            $0.families = [.large]
        }
        #expect(throws: Never.self) { try WidgetRuntime(program: valid) }
    }

    @Test func kitVersionRoundTripsUnderItsOwnKey() throws {
        let program = testProgram(layout: "root = Widget([])")
        let encoded = try JSONEncoder().encode(program)
        let object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(WidgetProgram.kitVersion == 4)
        #expect(object["kitVersion"] as? Int == WidgetProgram.kitVersion)
        #expect(object["libraryVersion"] == nil)
        #expect(object["languageVersion"] == nil)
        #expect(try JSONDecoder().decode(WidgetProgram.self, from: encoded) == program)
    }

    /// A bundle stored by a build before the kit version still decodes, so its document lists,
    /// and the runtime rejects it.
    @Test func legacyBundleDecodesAndIsRejected() throws {
        let legacy = Data("""
            {"programKey": "old", "revision": 2, "title": "Old", "summary": "", "permissions": [],
             "network": [], "families": ["small"], "libraryVersion": 2, "languageVersion": "1.2",
             "files": {"layout.openui": "root = Widget([])", "actions.js": "", "state.json": {}}}
            """.utf8)
        let program = try JSONDecoder().decode(WidgetProgram.self, from: legacy)
        #expect(program.kitVersion == 2)
        #expect(program.refresh == nil)
        #expect(program.families == [.small])
        #expect(throws: WidgetError.unsupportedProgram("kit version")) { try WidgetRuntime(program: program) }

        let reencoded = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(program)) as? [String: Any])
        #expect(reencoded["kitVersion"] as? Int == 2)
        #expect(reencoded["libraryVersion"] == nil)
        // The store's revision-conflict check compares decoded programs, so a legacy program must equal its re-encoding.
        #expect(try JSONDecoder().decode(WidgetProgram.self, from: JSONEncoder().encode(program)) == program)

        // Bundles from earlier version-3 builds carry `libraryVersion: 3`: kit version 3, which this build rejects.
        let three = Data(String(decoding: legacy, as: UTF8.self).replacingOccurrences(of: "\"libraryVersion\": 2", with: "\"libraryVersion\": 3")
            .replacingOccurrences(of: "\"1.2\"", with: "\"1.3\"").utf8)
        let previous = try JSONDecoder().decode(WidgetProgram.self, from: three)
        #expect(previous.kitVersion == 3)
        #expect(throws: WidgetError.unsupportedProgram("kit version")) { try WidgetRuntime(program: previous) }

        let neither = Data(String(decoding: legacy, as: UTF8.self).replacingOccurrences(of: "\"libraryVersion\": 2,", with: "").utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(WidgetProgram.self, from: neither) }
    }
}

