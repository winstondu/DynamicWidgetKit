import AppIntents
import DynamicWidgetKit
import SwiftUI
import WidgetKit

struct DisplayEntry: TimelineEntry {
    var date: Date = .now
    var widget: DynamicWidget?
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
        if current.widget?.refresh != nil {
            return Timeline(entries: [current], policy: .after(current.date.addingTimeInterval(300)))
        }
        return Timeline(entries: [current], policy: .never)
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
            var guidance: String?
            if refresh, document.program.refresh != nil {
                do {
                    _ = try await host.refresh(documentKey: key, revision: document.program.revision)
                    document = try host.store.document(id: key) ?? document
                } catch {
                    guidance = error.localizedDescription
                }
            }
            let date = Date.now
            return DisplayEntry(date: date, widget: DynamicWidget(document: document, now: date), guidance: guidance)
        } catch {
            return DisplayEntry(guidance: "Unlock iPhone and open the app to check this widget.")
        }
    }
}

struct DisplayWidget<Selection: DisplaySelection>: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Demo.display, intent: Selection.self, provider: DisplayProvider<Selection>()) { entry in
            Group {
                if let widget = entry.widget {
                    DynamicWidgetView(widget: widget, date: entry.date)
                        .overlay(alignment: .bottom) {
                            if let message = entry.guidance {
                                Text(message).font(.caption.bold()).multilineTextAlignment(.center)
                                    .padding(6).background(.black, in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                        .overlay(alignment: .topTrailing) {
                            Image(widget.programKey).resizable().frame(width: 25, height: 25)
                                .accessibilityHidden(true)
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
                if entry.widget?.sensitive == true {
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
