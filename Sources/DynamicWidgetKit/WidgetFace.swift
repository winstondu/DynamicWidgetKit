import SwiftUI
import WidgetKit

/// Immutable timeline payload. Rendering never needs a database or a network connection.
public struct WidgetFace: Sendable {
    public let documentKey: String
    public let revision: Int
    public let programKey: String
    public let content: WidgetNode
    public let families: [String]
    public let sensitive: Bool
    public let locationActions: Set<String>

    public init(document: WidgetDocument) throws {
        let runtime = try WidgetRuntime(program: document.program)
        self.content = try runtime.render(state: document.state)
        self.documentKey = document.id
        self.revision = document.program.revision
        self.programKey = document.program.programKey
        self.families = document.program.families
        self.sensitive = document.program.permissions.contains("location")
        self.locationActions = try Set(content.actions.filter {
            try runtime.requiresLocation(actionKey: $0, state: document.state)
        })
    }
}

private extension WidgetNode {
    var actions: [String] {
        switch self {
        case .stack(let children): children.flatMap(\.actions)
        case .button(_, let key, true): [key]
        default: []
        }
    }
}

public struct WidgetFaceView: View {
    private let face: WidgetFace
    private let date: Date
    @Environment(\.widgetFamily) private var family
    private var small: Bool { family == .systemSmall }
    private var large: Bool { family == .systemLarge }

    public init(face: WidgetFace, date: Date) {
        self.face = face
        self.date = date
    }

    public var body: some View {
        Group {
            if face.families.contains(small ? "small" : large ? "large" : "medium") {
                node(face.content).privacySensitive(face.sensitive)
            } else {
                Label("Choose a larger Display", systemImage: "rectangle.expand.vertical")
                    .font(.callout.bold())
            }
        }
    }

    private func node(_ item: WidgetNode) -> AnyView {
        switch item {
        case .text(let text):
            return AnyView(Text(text).font(.headline).lineLimit(2).minimumScaleFactor(0.7))
        case .progress(let progress):
            return AnyView(ProgressView(value: progress))
        case .metric(let name, let value):
            return AnyView(VStack(alignment: .leading, spacing: 0) {
                Text(name.uppercased()).font(.caption2.bold()).tracking(1.5)
                Text(value).font(.system(size: large ? 84 : 44, weight: .bold, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.4).contentTransition(.numericText())
            })
        case .subway(let value):
            return AnyView(SubwayView(value: value, compact: small, large: large, now: date))
        case .button(let label, let key, let enabled):
            let action = ExecuteWidgetAction(documentKey: face.documentKey, revision: face.revision, actionKey: key)
            return AnyView(Button(intent: action) {
                if face.locationActions.contains(key) {
                    Image(systemName: "arrow.clockwise").font(.headline).frame(width: 32, height: 30)
                } else {
                    let selected = label.hasPrefix("✓")
                    let fill = Color(red: 0.84, green: 0.98, blue: 0.46)
                    Text(label).font(.system(size: large ? 17 : small ? 12 : 14, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.65)
                        .frame(maxWidth: .infinity, minHeight: large ? 42 : small ? 28 : 36)
                        .foregroundStyle(selected ? Color.black : Color.white)
                        .background(selected ? fill : .white.opacity(0.15), in: Capsule())
                }
            }.buttonStyle(.plain).accessibilityLabel(label).disabled(!enabled))
        case .stack(let items):
            if case .subway = items.first {
                return AnyView(ZStack(alignment: .topTrailing) {
                    ForEach(items.indices, id: \.self) { node(items[$0]) }
                })
            }
            return AnyView(VStack(alignment: .leading, spacing: large ? 12 : 6) {
                if let first = items.first { node(first) }
                let columns = large || small ? 1 : 2
                ForEach(Array(stride(from: 1, to: items.count, by: columns)), id: \.self) { start in
                    HStack(spacing: 6) {
                        ForEach(start..<min(start + columns, items.count), id: \.self) { node(items[$0]) }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading))
        }
    }
}
