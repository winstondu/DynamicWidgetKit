import OpenUI
@_spi(OpenUIIntelligentUIParts) import OpenUIIntelligentUI
import SwiftUI
import WidgetKit

enum WidgetScheme: String, OpenUIChoice {
    case light, dark
}

/// A widget's vertical content, with gap in four-point steps.
@OpenUIName("Widget")
@OpenUIComponent
struct KitWidget: View {
    var children: [OIUNode]
    var gap: Double?
    var align: OIUAlign?
    var background: OIUColor?
    var scheme: WidgetScheme?

    var body: some View {
        WidgetContent(widget: self)
            .intelligentUIMode(scheme.map { $0 == .dark ? .dark : .light })
    }
}

// Read the theme inside the forced mode, just as the library does for a root Col.
private struct WidgetContent: View {
    let widget: KitWidget
    @Environment(\.intelligentTheme) private var theme
    @Environment(\.widgetPreviewMargin) private var previewMargin

    private var foreground: ThemeColor {
        if case let .value(background) = widget.background, let ink = onColor(background) {
            return ink
        }
        return theme.ink
    }

    var body: some View {
        let alignment = widget.align ?? .start
        let spacing = widget.gap.map { layoutPoints($0 * theme.spaceTight) }
        let background = widget.background.flatMap(theme.color)?.color
        VStack(alignment: alignment.horizontal, spacing: spacing) {
            ForEach(LayoutChild.items(widget.children)) { item in
                item.draw().frame(maxWidth: alignment == .stretch ? .infinity : nil, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: Alignment(horizontal: alignment.horizontal, vertical: .top))
        .fontDesign(theme.font)
        .intelligentForegroundStyle(foreground)
        .containerBackground(background ?? .clear, for: .widget)
        .background {
            if let previewMargin {
                (background ?? theme.canvas.color).padding(-previewMargin)
            }
        }
    }
}

extension OIUAlign {
    var horizontal: HorizontalAlignment {
        switch self {
        case .start, .stretch: .leading
        case .center: .center
        case .end: .trailing
        }
    }
}
