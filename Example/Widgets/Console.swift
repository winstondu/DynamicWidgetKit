import AppIntents
import DynamicWidgetKit
import SwiftUI
import WidgetKit

struct BrowseIntent: AppIntent {
    static let title: LocalizedStringResource = "Browse catalog"
    static let isDiscoverable = false
    @Parameter(title: "Direction") var direction: String

    init() {}
    init(_ direction: WidgetCatalog.Direction) { self.direction = direction.rawValue }

    func perform() async throws -> some IntentResult {
        if let move = WidgetCatalog.Direction(rawValue: direction) {
            try? await Demo.catalog().navigate(move)
            WidgetCenter.shared.reloadTimelines(ofKind: Demo.console)
        }
        return .result()
    }
}

struct DownloadIntent: AppIntent {
    static let title: LocalizedStringResource = "Download widget"
    static let isDiscoverable = false
    @Parameter(title: "Program") var key: String
    @Parameter(title: "Revision") var revision: Int

    init() {}
    init(_ item: CatalogItem) {
        key = item.id
        revision = item.revision
    }

    func perform() async throws -> some IntentResult {
        try? await Demo.download(key: key, revision: revision)
        return .result()
    }
}

struct ConsoleEntry: TimelineEntry {
    let date = Date()
    var catalog: CatalogSnapshot?
    var sample = false
}

struct ConsoleProvider: TimelineProvider {
    func placeholder(in context: Context) -> ConsoleEntry { ConsoleEntry(sample: true) }

    func getSnapshot(in context: Context, completion: @escaping (ConsoleEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : ConsoleEntry(catalog: try? Demo.catalog().snapshot()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ConsoleEntry>) -> Void) {
        let catalog = try? Demo.catalog().snapshot()
        let pending = catalog?.statuses.values.contains("Downloading…") == true
        completion(Timeline(entries: [ConsoleEntry(catalog: catalog)],
                            policy: pending ? .after(.now.addingTimeInterval(120)) : .never))
    }
}

struct ConsoleWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Demo.console, provider: ConsoleProvider()) { entry in
            ConsoleView(entry: entry)
                .containerBackground(for: .widget) {
                    LinearGradient(colors: [Color(red: 0.23, green: 0.19, blue: 0.52),
                                            Color(red: 0.11, green: 0.09, blue: 0.25)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
        }
        .configurationDisplayName("Console")
        .description("Browse and download widgets for Display.")
        .supportedFamilies([.systemMedium, .systemLarge])
        .onBackgroundURLSessionEvents(matching: Demo.sessionID) { _, completion in
            guard let transfers = Demo.transfers else { completion(); return }
            transfers.resumeEvents(completion: completion)
        }
    }
}

private struct ConsoleView: View {
    let entry: ConsoleEntry
    @Environment(\.widgetFamily) private var family
    private var large: Bool { family == .systemLarge }
    private let lime = Color(red: 0.84, green: 0.98, blue: 0.46)

    var body: some View {
        VStack(spacing: large ? 14 : 4) {
            HStack(spacing: 5) {
                Image("Mark").resizable().frame(width: 24, height: 24)
                Text("Console").font(.headline.bold())
                Spacer()
                if let catalog = entry.catalog, let page = catalog.page {
                    nav(.previous, "chevron.left", "Previous").disabled(!catalog.canGoBack)
                    Text("\(catalog.number) / \(max(1, (page.total + 1) / 2))")
                        .font(.caption.bold()).monospacedDigit()
                        .accessibilityLabel("Page \(catalog.number)")
                    nav(.next, "chevron.right", "Next").disabled(page.nextCursor == nil)
                    nav(.reload, "arrow.clockwise", "Refresh catalog")
                }
            }
            if entry.sample {
                sample("travel", "Travel checklist", "No permissions")
                sample("subway", "NYC subway", "Location")
            } else if let catalog = entry.catalog, let page = catalog.page {
                ForEach(page.items) { item in
                    let status = catalog.status(item)
                    HStack(spacing: 9) {
                        icon(item.id)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title).font(.subheadline.bold())
                            Text(item.permissionText).font(.caption2.weight(.medium)).foregroundStyle(lime)
                            Text(item.summary).font(.caption2).foregroundStyle(.secondary).lineLimit(large ? 2 : 1)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Button(intent: DownloadIntent(item)) {
                            VStack(spacing: 1) {
                                Text(status).font(.caption.bold())
                                if status == "Downloaded" { Text("Choose in Display").font(.system(size: 9)) }
                            }.padding(.horizontal, 9).frame(minHeight: 32)
                                .foregroundStyle(.black).background(lime, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(status == "Downloaded" || status == "Downloading…")
                        .accessibilityLabel("\(status) \(item.title)")
                    }.frame(maxHeight: large ? 95 : 56)
                }
                if page.items.isEmpty { Text("No widgets available") }
                if let error = catalog.error {
                    Button(error, intent: BrowseIntent(.reload)).font(.caption2).buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            } else {
                Spacer()
                Button(entry.catalog?.error ?? "Load catalog", intent: BrowseIntent(.reload))
                    .buttonStyle(.borderedProminent).tint(lime).foregroundStyle(.black)
                Spacer()
            }
        }.lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(.white)
    }

    private func nav(_ direction: WidgetCatalog.Direction, _ symbol: String, _ label: String) -> some View {
        Button(intent: BrowseIntent(direction)) {
            Image(systemName: symbol).font(.caption.bold()).frame(width: 26, height: 26)
                .background(.white.opacity(0.14), in: Circle())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }

    private func icon(_ id: String) -> some View {
        Image(["subway", "travel", "counter"].contains(id) ? id : "Mark")
            .resizable().frame(width: large ? 48 : 32, height: large ? 48 : 32)
    }

    private func sample(_ id: String, _ name: String, _ permission: String) -> some View {
        HStack {
            icon(id)
            VStack(alignment: .leading) {
                Text(name).font(.subheadline.bold())
                Text(permission).font(.caption).foregroundStyle(lime)
            }
            Spacer()
            Text("Download").font(.caption.bold()).foregroundStyle(lime)
        }.frame(maxHeight: .infinity)
    }
}
