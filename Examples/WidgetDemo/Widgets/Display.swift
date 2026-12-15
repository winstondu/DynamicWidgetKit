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
        let (document, guidance) = await loadDocument(configuration, refresh: true)
        let date = Date.now
        if let document, document.program.refresh != nil {
            let entries = (0..<5).map { minute in
                let entryDate = date.addingTimeInterval(TimeInterval(minute * 60))
                return DisplayEntry(
                    date: entryDate,
                    widget: DynamicWidget(document: document, now: entryDate),
                    guidance: guidance
                )
            }
            return Timeline(entries: entries, policy: .after(date.addingTimeInterval(300)))
        }
        return Timeline(entries: [displayEntry(document: document, date: date, guidance: guidance)], policy: .never)
    }

    private func entry(_ configuration: Selection, refresh: Bool) async -> DisplayEntry {
        let (document, guidance) = await loadDocument(configuration, refresh: refresh)
        return displayEntry(document: document, date: .now, guidance: guidance)
    }

    private func loadDocument(
        _ configuration: Selection,
        refresh: Bool
    ) async -> (document: WidgetDocument?, guidance: String?) {
        do {
            let host = try Demo.host()
            guard let key = configuration.documentID else {
                let empty = try host.store.documents().isEmpty
                return (nil, empty ? "Download in Console, then choose here."
                    : "Touch and hold → Edit Widget → Choose")
            }
            guard var document = try host.store.document(id: key) else {
                return (nil, "Widget removed. Choose another in Edit Widget.")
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
            return (document, guidance)
        } catch {
            return (nil, "Unlock iPhone and open the app to check this widget.")
        }
    }

    private func displayEntry(document: WidgetDocument?, date: Date, guidance: String?) -> DisplayEntry {
        DisplayEntry(date: date, widget: document.map { DynamicWidget(document: $0, now: date) }, guidance: guidance)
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
