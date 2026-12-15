import AppIntents
import DynamicWidgetKit
import SwiftUI
import WidgetKit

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
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .onBackgroundURLSessionEvents(matching: Demo.sessionID) { _, completion in
            guard let transfers = Demo.transfers else { completion(); return }
            transfers.resumeEvents(completion: completion)
        }
    }
}

private struct ConsoleView: View {
    let entry: ConsoleEntry
    @Environment(\.widgetFamily) private var family
    private var small: Bool { family == .systemSmall }
    private var large: Bool { family == .systemLarge }
    private let lime = Color(red: 0.84, green: 0.98, blue: 0.46)

    var body: some View {
        VStack(spacing: large ? 14 : 4) {
            HStack(spacing: 5) {
                Image("Mark").resizable().frame(width: 24, height: 24)
                if !small || entry.catalog?.page == nil { Text("Console").font(.headline.bold()) }
                Spacer(minLength: 0)
                if let catalog = entry.catalog, let page = catalog.page {
                    nav(.previous, "chevron.left", "Previous").disabled(!catalog.canGoBack)
                    if !small {
                        Text("\(catalog.number) / \(max(1, (page.total + 1) / 2))")
                            .font(.caption.bold()).monospacedDigit()
                            .accessibilityLabel("Page \(catalog.number)")
                    }
                    nav(.next, "chevron.right", "Next").disabled(page.nextCursor == nil)
                    nav(.reload, "arrow.clockwise", "Refresh catalog")
                }
            }
            if entry.sample {
                sample("travel", "Travel checklist", permissions: [], network: [])
                sample("subway", "NYC subway", permissions: ["location"], network: ["realtimerail.nyc"])
            } else if let catalog = entry.catalog, let page = catalog.page {
                ForEach(page.items) { item in
                    if large {
                        largeCard(item, status: catalog.status(item), single: page.items.count == 1)
                    } else {
                        HStack(spacing: small ? 6 : 9) {
                            icon(item.id)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title).font(small ? .caption.bold() : .subheadline.bold())
                                    .lineLimit(1).minimumScaleFactor(small ? 0.8 : 1)
                                if small {
                                    permissionIndicators(for: item)
                                } else {
                                    Text(item.permissionText).font(.caption2.bold()).foregroundStyle(lime)
                                    Text(item.summary).font(.caption2).foregroundStyle(.white.opacity(0.9))
                                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            download(item, status: catalog.status(item))
                        }.frame(maxHeight: small ? 42 : 56)
                    }
                }
                if page.items.isEmpty { Text("No widgets available") }
                if let error = catalog.error {
                    Button(error, intent: BrowseIntent(.reload)).font(.caption2).buttonStyle(.plain)
                }
                if !large { Spacer(minLength: 0) }
            } else {
                Spacer()
                Button(entry.catalog?.error ?? "Load catalog", intent: BrowseIntent(.reload))
                    .buttonStyle(.borderedProminent).tint(lime).foregroundStyle(.black)
                Spacer()
            }
        }.lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(.white)
    }

    private func largeCard(_ item: CatalogItem, status: String, single: Bool) -> some View {
        let layout = single ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: single ? .center : .leading, spacing: 12) {
            layout {
                icon(item.id, size: single ? 74 : 44)
                VStack(alignment: single ? .center : .leading, spacing: 4) {
                    Text(item.title).font(single ? .title2.bold() : .headline)
                    Text(item.permissionText).font(.caption.bold()).foregroundStyle(lime)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                if !single {
                    Spacer(minLength: 0)
                    download(item, status: status)
                }
            }
            Text(item.summary).font(single ? .body : .subheadline)
                .foregroundStyle(.white.opacity(0.9)).lineLimit(2)
            if single { download(item, status: status) }
        }
        .multilineTextAlignment(single ? .center : .leading)
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder
    private func download(_ item: CatalogItem, status: String) -> some View {
        let inactive = status == "Downloaded" || status == "Downloading…"
        let label = Group {
            if small {
                let symbol = switch status {
                case "Downloaded": "checkmark"
                case "Downloading…": "hourglass"
                case "Retry": "arrow.clockwise"
                case "Update": "arrow.triangle.2.circlepath"
                default: "arrow.down"
                }
                Image(systemName: symbol).font(.caption.bold()).frame(width: 28, height: 28)
            } else {
                VStack(spacing: 1) {
                    Text(status).font(.caption.bold())
                    if status == "Downloaded" {
                        Text("Choose in Display").font(.system(size: 9))
                    }
                }.padding(.horizontal, 9).frame(minHeight: 32)
            }
        }
        .foregroundStyle(inactive ? lime : .black)
        .background(inactive ? lime.opacity(0.12) : lime, in: Capsule())
        if inactive {
            label.accessibilityElement(children: .combine)
                .accessibilityLabel("\(status) \(item.title)")
                .accessibilityHint(status == "Downloaded" ? "Choose in Display" : "")
        } else {
            Button(intent: DownloadIntent(item)) { label }
                .buttonStyle(.plain).accessibilityLabel("\(status) \(item.title)")
        }
    }

    private func nav(_ direction: WidgetCatalog.Direction, _ symbol: String, _ label: String) -> some View {
        Button(intent: BrowseIntent(direction)) {
            Image(systemName: symbol).font(.caption.bold()).frame(width: 26, height: 26)
                .background(.white.opacity(0.14), in: Circle())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }

    private func icon(_ id: String, size: CGFloat? = nil) -> some View {
        let side = size ?? (large ? 48 : small ? 24 : 32)
        return Image(["subway", "travel", "counter"].contains(id) ? id : "Mark")
            .resizable().frame(width: side, height: side)
    }

    private func permissionIndicators(for item: CatalogItem) -> some View {
        permissionIndicators(
            permissions: item.permissions,
            network: item.network,
            accessibilityLabel: item.permissionText
        )
    }

    private func permissionIndicators(
        permissions: [String],
        network: [String],
        accessibilityLabel: String
    ) -> some View {
        HStack(spacing: 4) {
            if permissions.contains(where: { $0.caseInsensitiveCompare("location") == .orderedSame }) {
                Image(systemName: "location.fill")
            }
            if !network.isEmpty {
                Image(systemName: "globe")
            }
            if permissions.isEmpty && network.isEmpty {
                Image(systemName: "checkmark.shield")
                Text("None")
            }
        }
        .font(.caption2)
        .foregroundStyle(lime)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    private func sample(
        _ id: String,
        _ name: String,
        permissions: [String],
        network: [String]
    ) -> some View {
        let permissionText = (permissions.map(\.capitalized) + network)
            .joined(separator: " · ")
        let accessibilityLabel = permissionText.isEmpty ? "No permissions" : permissionText
        return HStack {
            icon(id)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(small ? .caption.bold() : .subheadline.bold())
                    .lineLimit(1).minimumScaleFactor(small ? 0.8 : 1)
                if small {
                    permissionIndicators(
                        permissions: permissions,
                        network: network,
                        accessibilityLabel: accessibilityLabel
                    )
                } else {
                    Text(accessibilityLabel).font(.caption.bold()).foregroundStyle(lime)
                }
            }
            Spacer(minLength: 0)
            if small {
                Image(systemName: "arrow.down").foregroundStyle(lime)
            } else {
                Text("Download").font(.caption.bold()).foregroundStyle(lime)
            }
        }.frame(maxHeight: .infinity)
    }
}
