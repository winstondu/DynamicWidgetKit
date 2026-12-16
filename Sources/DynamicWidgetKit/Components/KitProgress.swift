import OpenUI
import OpenUIIntelligentUI
import SwiftUI

/// A linear bar showing the fraction completed, from zero to one.
@OpenUIName("Progress")
@OpenUIComponent
struct KitProgress: View {
    var value: Double
    var color: OIUColor?
    @Environment(\.intelligentTheme) private var theme

    private var fraction: Double { min(1, max(0, value)) }

    // WidgetKit jumps across a zero scale. Keep the transform invertible
    // with a subpixel fill at zero, while accessibility still reports 0%.
    var fillScale: Double { max(fraction, 0.000001) }

    var body: some View {
        // ImageRenderer cannot flatten the platform-backed linear ProgressView.
        Capsule()
            .fill(theme.ink.color.opacity(0.14))
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(color.flatMap(theme.color)?.color ?? theme.ink.color)
                    .scaleEffect(x: fillScale, anchor: .leading)
            }
            .frame(idealWidth: 100, maxWidth: .infinity)
            .frame(height: 4)
            .accessibilityElement()
            .accessibilityLabel("Progress")
            .accessibilityValue(Text(fraction, format: .percent))
    }
}
