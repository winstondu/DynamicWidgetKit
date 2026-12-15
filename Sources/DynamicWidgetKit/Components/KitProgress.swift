import OpenUI
@_spi(OpenUIIntelligentUIParts) import OpenUIIntelligentUI
import SwiftUI

/// A linear bar showing the fraction completed, from zero to one.
@OpenUIName("Progress")
@OpenUIComponent
struct KitProgress: View {
    var value: Double
    var color: OIUColor?
    @Environment(\.intelligentTheme) private var theme

    var body: some View {
        // ImageRenderer cannot flatten the platform-backed linear ProgressView.
        let fraction = min(1, max(0, value))
        Capsule()
            .fill(theme.ink.color.opacity(0.14))
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(color.flatMap(theme.color)?.color ?? theme.ink.color)
                    .scaleEffect(x: fraction, anchor: .leading)
            }
            .frame(idealWidth: 100, maxWidth: .infinity)
            .frame(height: 4)
            .accessibilityElement()
            .accessibilityLabel("Progress")
            .accessibilityValue(Text(fraction, format: .percent))
    }
}
