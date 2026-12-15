import OpenUI
@_spi(OpenUIIntelligentUIParts) import OpenUIIntelligentUI
import SwiftUI

enum TimeFormat: String, OpenUIChoice {
    case relative, timer, offset, time, date

    var style: Text.DateStyle {
        switch self {
        case .relative: .relative
        case .timer: .timer
        case .offset: .offset
        case .time: .time
        case .date: .date
        }
    }
}

enum TimeSize: String, OpenUIChoice {
    case xs, sm, md, lg

    var points: CGFloat {
        switch self {
        case .xs: 12
        case .sm: 14
        case .md: 16
        case .lg: 18
        }
    }
}

/// A locale-aware date or live interval, given Unix milliseconds.
@OpenUIName("Time")
@OpenUIComponent
struct KitTime: View {
    var at: Double
    var format: TimeFormat?
    var size: TimeSize?
    var color: OIUColor?
    @Environment(\.intelligentTheme) private var theme

    var body: some View {
        Text(Date(timeIntervalSince1970: at / 1_000), style: (format ?? .relative).style)
            .font(.system(size: (size ?? .md).points, design: theme.font))
            .intelligentForegroundStyle(color.flatMap(theme.color))
    }
}
