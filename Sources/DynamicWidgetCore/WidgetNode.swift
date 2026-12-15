import Foundation

/// A resolved layout: the typed, validated tree that a renderer draws.
///
/// `WidgetRuntime.render` produces it from the OpenUILang element tree, so a renderer never reads
/// untyped props. Every appearance choice is in `style`, which the layout supplies.
public struct WidgetNode: Hashable, Sendable {
    /// `Col` (and the `Widget` root), `Row` or `Layers`.
    public enum Axis: String, Hashable, Sendable { case col, row, layers }
    /// Cross-axis alignment (the layout's `Align`). `baseline` applies to rows and is `center` elsewhere.
    public enum StackAlignment: String, Hashable, Sendable { case start, center, end, baseline }
    /// The system date styles that keep updating without a new timeline entry.
    public enum TimeFormat: String, Hashable, Sendable { case relative, timer, offset, time, date }

    public indirect enum Kind: Hashable, Sendable {
        /// `gap` is in points (the layout writes 4-point steps).
        case stack(Axis, gap: Double?, alignment: StackAlignment, children: [WidgetNode])
        case text(String)
        case time(Date, TimeFormat)
        /// An SF Symbol name.
        case icon(String)
        /// A fraction from 0 through 1.
        case progress(Double)
        /// `actionID` identifies the button to `WidgetRuntime.perform`. `label` is for accessibility.
        case button(actionID: String, isEnabled: Bool, label: String?, content: WidgetNode)
        case spacer(minLength: Double?)
        case divider
    }

    public var kind: Kind
    public var style: WidgetStyle

    public init(_ kind: Kind, style: WidgetStyle = WidgetStyle()) {
        self.kind = kind
        self.style = style
    }
}

/// Appearance supplied by the layout. A nil property leaves the inherited or system value alone.
public struct WidgetStyle: Hashable, Sendable {
    public enum Weight: String, Hashable, Sendable { case light, normal, medium, semibold, bold, heavy }
    public enum Design: String, Hashable, Sendable { case `default`, rounded, serif, monospaced }
    public enum TextAlignment: String, Hashable, Sendable { case start, center, end }
    public enum Scheme: String, Hashable, Sendable { case light, dark }
    public enum Alignment: String, Hashable, Sendable {
        case topStart, top, topEnd, start, center, end, bottomStart, bottom, bottomEnd
    }
    /// A fixed length in points (a number), or all the space the parent offers (`"100%"`).
    public enum Length: Hashable, Sendable { case points(Double), fill }
    /// A corner radius in points (a number), or a capsule (`"full"`).
    public enum Radius: Hashable, Sendable { case points(Double), full }

    // Text. These apply to the node and are inherited by its descendants.
    public var size: Double?
    public var weight: Weight?
    public var design: Design?
    public var color: WidgetColor?
    public var maxLines: Int?
    public var minScale: Double?
    public var tabularNums: Bool?
    public var tracking: Double?
    public var textAlign: TextAlignment?

    // Box. Applied in this order: padding, frame, background clipped to `radius`, opacity.
    // Lengths are in points; the layout writes padding in 4-point steps.
    public var padding: Double?
    public var paddingX: Double?
    public var paddingY: Double?
    public var width: Length?
    public var height: Length?
    public var minWidth: Double?
    public var minHeight: Double?
    /// Where the content sits inside a frame larger than itself.
    public var align: Alignment?
    /// On the root node this is the widget's container background.
    public var background: WidgetColor?
    public var radius: Radius?
    public var opacity: Double?

    // Environment for the node and its descendants.
    public var tint: WidgetColor?
    public var scheme: Scheme?

    public init() {}
}

/// OpenUI's color tokens, drawn as the hierarchical styles: `ink` primary, `muted` secondary,
/// `faint` tertiary, `surface` quaternary.
public enum WidgetColor: Hashable, Sendable {
    case ink, muted, faint, surface, tint, transparent
    /// Components from 0 through 1.
    case rgba(red: Double, green: Double, blue: Double, alpha: Double)

    /// Reads `ink`, `muted`, `faint`, `surface`, `tint`, `transparent`, `white`, `black`,
    /// `#RRGGBB` or `#RRGGBBAA`.
    public init?(_ text: String) {
        switch text {
        case "ink": self = .ink
        case "muted": self = .muted
        case "faint": self = .faint
        case "surface": self = .surface
        case "tint": self = .tint
        case "transparent": self = .transparent
        case "white": self = .rgba(red: 1, green: 1, blue: 1, alpha: 1)
        case "black": self = .rgba(red: 0, green: 0, blue: 0, alpha: 1)
        default:
            let digits = text.dropFirst()
            guard text.first == "#", digits.count == 6 || digits.count == 8,
                  digits.utf8.allSatisfy({ UInt8(ascii: "0") ... UInt8(ascii: "9") ~= $0
                      || UInt8(ascii: "a") ... UInt8(ascii: "f") ~= $0 || UInt8(ascii: "A") ... UInt8(ascii: "F") ~= $0 }),
                  var value = UInt32(digits, radix: 16) else { return nil }
            if digits.count == 6 { value = value << 8 | 0xFF }
            func channel(_ shift: UInt32) -> Double { Double(value >> shift & 0xFF) / 255 }
            self = .rgba(red: channel(24), green: channel(16), blue: channel(8), alpha: channel(0))
        }
    }
}
