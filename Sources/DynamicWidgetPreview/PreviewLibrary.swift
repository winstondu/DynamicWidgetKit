import DynamicWidgetKit
import OpenUI
import SwiftUI

enum PreviewLibrary {
    static let library = OpenUILibrary(
        root: PreviewStack.self,
        components: [
            PreviewStack.self, PreviewText.self, PreviewMetric.self, PreviewProgress.self,
            PreviewButton.self, PreviewIf.self, PreviewSubway.self, PreviewRefresh.self
        ]
    )
}

@OpenUIName("Stack")
@OpenUIComponent
struct PreviewStack: View {
    var children: OpenUIChildren

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            children
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

@OpenUIName("Text")
@OpenUIComponent
struct PreviewText: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.title3.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
    }
}

@OpenUIName("Metric")
@OpenUIComponent
struct PreviewMetric: View {
    var label: String
    // OpenUI's Int decoder excludes the top end of the safe integer range.
    var value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.headline)
                .foregroundStyle(.secondary)
            if let integer = Int(exactly: value) {
                Text(integer, format: .number)
                    .font(.largeTitle.weight(.bold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: value))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

@OpenUIName("Progress")
@OpenUIComponent
struct PreviewProgress: View {
    var value: Double

    var body: some View {
        ProgressView(value: min(1, max(0, value)))
            .progressViewStyle(.linear)
            .accessibilityLabel("Progress")
    }
}

@OpenUIName("Button")
@OpenUIComponent
struct PreviewButton: View {
    var label: String
    var action: OpenUIActionPlan
    var enabled: Bool?

    var body: some View {
        Button {
            action()
        } label: {
            Text(label)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(enabled == false)
    }
}

@OpenUIName("If")
@OpenUIComponent
struct PreviewIf: View {
    var condition: Bool
    var thenContent: OpenUIChild
    var elseContent: OpenUIChild

    var body: some View {
        if condition {
            thenContent
        } else {
            elseContent
        }
    }
}

@OpenUIName("Subway")
@OpenUIComponent
struct PreviewSubway: View {
    var station: String

    var body: some View {
        SubwayView(value: station, compact: false, large: true)
            .frame(minHeight: 235)
            .padding(14)
            .background(.black, in: RoundedRectangle(cornerRadius: 20))
    }
}

@OpenUIName("Refresh")
@OpenUIComponent
struct PreviewRefresh: View {
    var label: String
    @Environment(PreviewDraft.self) private var draft

    var body: some View {
        Button {
            draft.isRefreshing = true
        } label: {
            HStack {
                if draft.isRefreshing {
                    ProgressView()
                    Text("Finding station…")
                } else {
                    Label(label, systemImage: "location.fill")
                }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(!draft.allowsRefresh || draft.isRefreshing)
    }
}
