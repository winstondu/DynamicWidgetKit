import AppIntents
import DynamicWidgetKit
import SwiftUI
import WidgetKit

struct DisplayEntry: TimelineEntry {
    var date: Date = .now
    var face: WidgetFace?
    var guidance: String?
    var sample = false
}

protocol DisplaySelection: WidgetConfigurationIntent {
    var documentID: String? { get }
}

extension SelectWidgetIntent: DisplaySelection {}
extension SelectDocumentIntent: DisplaySelection {}

struct DisplayProvider<Selection: DisplaySelection>: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DisplayEntry { DisplayEntry(sample: true) }

    func snapshot(for configuration: Selection, in context: Context) async -> DisplayEntry {
        context.isPreview ? placeholder(in: context) : await entry(configuration, refresh: false)
    }

    func timeline(for configuration: Selection, in context: Context) async -> Timeline<DisplayEntry> {
        let current = await entry(configuration, refresh: true)
        guard current.face?.sensitive == true else { return Timeline(entries: [current], policy: .never) }
        // Advance past departed trains even if WidgetKit defers our next network refresh.
        var entries = [current]
        for minute in 1...10 {
            var next = current
            next.date = current.date.addingTimeInterval(Double(minute * 60))
            entries.append(next)
        }
        return Timeline(entries: entries, policy: .after(current.date.addingTimeInterval(300)))
    }

    private func entry(_ configuration: Selection, refresh: Bool) async -> DisplayEntry {
        do {
            let host = try Demo.host()
            guard let key = configuration.documentID else {
                let empty = try host.store.documents().isEmpty
                return DisplayEntry(guidance: empty ? "Download in Console, then choose here."
                    : "Touch and hold → Edit Widget → Choose")
            }
            guard var document = try host.store.document(id: key) else {
                return DisplayEntry(guidance: "Widget removed. Choose another in Edit Widget.")
            }
            var face = try WidgetFace(document: document)
            var guidance: String?
            if refresh, let action = face.locationActions.sorted().first,
               case .string(let value) = document.state["station"], needsUpdate(value) {
                do {
                    document = try await host.execute(documentKey: key,
                        revision: document.program.revision, actionKey: action)
                    face = try WidgetFace(document: document)
                } catch {
                    guidance = error.localizedDescription
                }
            }
            return DisplayEntry(face: face, guidance: guidance)
        } catch {
            return DisplayEntry(guidance: "Unlock iPhone and open the app to check this widget.")
        }
    }

    private func needsUpdate(_ value: String) -> Bool {
        guard let board = try? JSONDecoder().decode(SubwayBoard.self, from: Data(value.utf8)) else { return true }
        return Date().timeIntervalSince1970 - Double(board.updated) >= 290
    }
}

struct DisplayWidget<Selection: DisplaySelection>: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Demo.display, intent: Selection.self, provider: DisplayProvider<Selection>()) { entry in
            Group {
                if let face = entry.face {
                    WidgetFaceView(face: face, date: entry.date)
                        .overlay(alignment: .bottom) {
                            if let message = entry.guidance {
                                Text(message).font(.caption.bold()).multilineTextAlignment(.center)
                                    .padding(6).background(.black, in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                        .overlay(alignment: .topTrailing) {
                            if ["travel", "counter"].contains(face.programKey) {
                                Image(face.programKey).resizable().frame(width: 25, height: 25)
                                    .accessibilityHidden(true)
                            }
                        }
                } else if entry.sample {
                    VStack(alignment: .leading) {
                        Label("Counter", systemImage: "number").font(.headline)
                        Text("41").font(.system(size: 44, weight: .bold, design: .rounded))
                        Text("Add one").font(.caption.bold()).frame(maxWidth: .infinity)
                            .padding(6).background(.white.opacity(0.18), in: Capsule())
                    }
                } else {
                    VStack(spacing: 7) {
                        Image("Mark").resizable().frame(width: 34, height: 34)
                        Text("Choose a widget").font(.headline)
                        Text(entry.guidance ?? "").font(.caption).foregroundStyle(.secondary)
                    }.multilineTextAlignment(.center).minimumScaleFactor(0.75)
                }
            }
            .foregroundStyle(.white)
            .containerBackground(for: .widget) {
                if entry.face?.sensitive == true {
                    Color.black
                } else {
                    LinearGradient(colors: [Color(red: 0.39, green: 0.34, blue: 0.91),
                                            Color(red: 0.16, green: 0.14, blue: 0.38)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
        }
        .configurationDisplayName("Display")
        .description("Choose one downloaded widget for each placement.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .promptsForUserConfiguration()
    }
}
