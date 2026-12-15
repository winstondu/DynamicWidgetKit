import DynamicWidgetKit
import SwiftUI
import WidgetKit

struct Library: View {
    @Environment(\.scenePhase) private var phase
    @State private var documents: [WidgetDocument] = []
    @State private var snapshot: CatalogSnapshot?
    @State private var busy = false
    @State private var presentation = LibraryPresentation()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(documents) { document in
                        NavigationLink(value: document.id) {
                            HStack(spacing: 14) {
                                icon(document.program.programKey)
                                VStack(alignment: .leading) {
                                    Text(document.title).font(.headline)
                                    Text("Preview small, medium, and large").font(.caption).foregroundStyle(.secondary)
                                }
                            }.padding(.vertical, 4)
                        }.swipeActions {
                            Button("Remove", role: .destructive) { requestRemoval(document) }
                            Button("Duplicate") { duplicate(document) }.tint(.indigo)
                            Button("Rename") { requestRename(document) }.tint(.orange)
                        }.contextMenu {
                            Button("Rename", systemImage: "pencil") { requestRename(document) }
                            Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(document) }
                            Button("Remove", systemImage: "trash", role: .destructive) { requestRemoval(document) }
                        }
                    }
                } header: {
                    if !documents.isEmpty { Text("Installed") }
                } footer: {
                    Text("Add Display to your Home Screen and choose a downloaded widget. Add Console to browse from there.")
                }
                Section {
                    if let page = snapshot?.page {
                        ForEach(page.items) { item in catalogRow(item) }
                        HStack {
                            Button("Previous", systemImage: "chevron.left") { navigate(.previous) }
                                .disabled(snapshot?.canGoBack != true)
                            Spacer()
                            Text("Page \(snapshot?.number ?? 1)").font(.caption.bold())
                            Spacer()
                            Button("Next", systemImage: "chevron.right") { navigate(.next) }
                                .disabled(page.nextCursor == nil)
                        }.buttonStyle(.borderless).disabled(busy)
                    } else if busy {
                        ProgressView()
                    } else {
                        Button("Load catalog") { navigate(.reload) }
                    }
                    if let message = snapshot?.error {
                        Button(message) { navigate(.reload) }
                    }
                } header: {
                    HStack {
                        Text("Catalog")
                        Spacer()
                        Button("Refresh", systemImage: "arrow.clockwise") { navigate(.reload) }
                            .labelStyle(.iconOnly).disabled(busy)
                    }
                }
            }
            .navigationTitle("Widgets")
            .toolbar {
                Button("Permissions", systemImage: "checklist") { presentation.permissions = true }
            }
            .navigationDestination(for: String.self) { id in
                if let document = documents.first(where: { $0.id == id }) {
                    PreviewScreen(document: document)
                }
            }
            .onAppear(perform: viewAppeared)
            .onChange(of: phase) { _, value in scenePhaseChanged(value) }
            .sheet(isPresented: $presentation.permissions) {
                Permissions { presentation.permissions = false }
            }
            .alert("Rename widget", isPresented: $presentation.isRenaming) {
                TextField("Title", text: $presentation.title)
                Button("Save", action: saveRename)
                Button("Cancel", role: .cancel, action: cancelRename)
            }
            .alert("Remove widget and its saved state?", isPresented: $presentation.isRemoving) {
                Button("Remove", role: .destructive, action: confirmRemoval)
                Button("Cancel", role: .cancel, action: cancelRemoval)
            }
            .alert("Unable to complete", isPresented: $presentation.hasError) {
                Button("OK", action: dismissError)
            } message: { Text(presentation.error ?? "") }
        }
    }

    private func icon(_ key: String) -> some View {
        Image(["travel", "subway", "counter"].contains(key) ? key : "Mark")
            .resizable().frame(width: 46, height: 46)
    }

    private func catalogRow(_ item: CatalogItem) -> some View {
        let status = snapshot?.status(item) ?? "Download"
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                icon(item.id)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(.headline)
                    Text(item.permissionText).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(status) { download(item) }
                .buttonStyle(.bordered).buttonBorderShape(.capsule).font(.caption.bold())
                .disabled(busy || status == "Downloaded" || status == "Downloading…")
                .accessibilityIdentifier("download-" + item.id)
            }
            Text(item.summary).font(.subheadline).foregroundStyle(.secondary)
        }.padding(.vertical, 8)
    }

    private func navigate(_ direction: WidgetCatalog.Direction) {
        guard !busy else { return }
        busy = true
        Task { await navigateCatalog(direction) }
    }

    private func navigateCatalog(_ direction: WidgetCatalog.Direction) async {
        defer { busy = false; reload(); Demo.reload() }
        try? await Demo.catalog().navigate(direction)
    }

    private func reload() {
        do {
            documents = try Demo.store().documents()
            snapshot = try Demo.catalog().snapshot()
        } catch { presentation.error = error.localizedDescription }
    }

    private func edit(_ body: (WidgetStore) throws -> Void) {
        do {
            try body(Demo.store())
            Demo.reload()
            reload()
        } catch { presentation.error = error.localizedDescription }
    }

    private func duplicate(_ document: WidgetDocument) {
        edit { _ = try $0.duplicate(id: document.id) }
    }

    private func requestRename(_ document: WidgetDocument) {
        presentation.title = document.title
        presentation.renaming = document
    }

    private func requestRemoval(_ document: WidgetDocument) {
        presentation.removing = document
    }

    private func saveRename() {
        guard let document = presentation.renaming else { return }
        edit { try $0.rename(id: document.id, title: presentation.title) }
    }

    private func cancelRename() {
        presentation.renaming = nil
    }

    private func confirmRemoval() {
        guard let document = presentation.removing else { return }
        edit { try $0.remove(id: document.id) }
        presentation.removing = nil
    }

    private func cancelRemoval() {
        presentation.removing = nil
    }

    private func dismissError() {
        presentation.error = nil
    }

    private func viewAppeared() {
        reload()
        if snapshot?.page == nil { navigate(.reload) }
    }

    private func scenePhaseChanged(_ value: ScenePhase) {
        if value == .active { reload() }
    }

    private func download(_ item: CatalogItem) {
        busy = true
        Task { await downloadProgram(item) }
    }

    private func downloadProgram(_ item: CatalogItem) async {
        defer { busy = false; reload() }
        do {
            try await Demo.download(key: item.id, revision: item.revision)
        } catch {
            presentation.error = error.localizedDescription
        }
    }

    private struct LibraryPresentation {
        var permissions = false
        var error: String?
        var renaming: WidgetDocument?
        var title = ""
        var removing: WidgetDocument?

        var isRenaming: Bool {
            get { renaming != nil }
            set { if !newValue { renaming = nil } }
        }

        var isRemoving: Bool {
            get { removing != nil }
            set { if !newValue { removing = nil } }
        }

        var hasError: Bool {
            get { error != nil }
            set { if !newValue { error = nil } }
        }
    }
}

/// Shown instead of the library when the build has no App Group, so the app cannot read the widgets' storage.
struct AppGroupDirections: View {
    @State private var permissions = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("App Group not configured", systemImage: "externaldrive.badge.xmark")
                        .font(.headline)
                    Text(Demo.setupDirections)
                        .font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityIdentifier("app-group-directions")
                }
                Section("Download Widgets to use") {
                    Text("Add Console type widget to your Home Screen and download a widget from it. Then add Display widget and choose the downloaded widget.")
                        .font(.subheadline)
                }
            }
            .navigationTitle("Widgets")
            .toolbar {
                Button("Permissions", systemImage: "checklist") { permissions = true }
            }
            .sheet(isPresented: $permissions) {
                Permissions { permissions = false }
            }
        }
    }
}

private struct PreviewScreen: View {
    @State var document: WidgetDocument

    var body: some View {
        WidgetGallery(document: document)
            .navigationTitle(document.title)
            .navigationBarTitleDisplayMode(.inline)
            .background(Color(.systemGroupedBackground))
    }
}

private struct WidgetGallery: View {
    @State var document: WidgetDocument
    @Environment(\.scenePhase) private var phase
    private let sizes: [(WidgetFamily, String, CGFloat, CGFloat)] = [
        (.systemSmall, "Small", 158, 158),
        (.systemMedium, "Medium", 338, 158),
        (.systemLarge, "Large", 338, 354)
    ]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 18) {
                ForEach(sizes, id: \.1) { family, title, width, height in
                    VStack(spacing: 10) {
                        DynamicWidgetView(widget: DynamicWidget(document: document), date: .now, family: family)
                            .widgetActionHandler(.perform { try? await WidgetHost.perform($0) })
                            .frame(width: width, height: height, alignment: .topLeading)
                            .clipShape(RoundedRectangle(cornerRadius: 22))
                            .shadow(color: .black.opacity(0.12), radius: 14, y: 7)
                        Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
            }.padding(22)
        }
        .task { await refreshWhileVisible() }
    }

    private func refreshWhileVisible() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            guard phase == .active else { continue }
            if let current = try? Demo.store().document(id: document.id) { document = current }
        }
    }
}
