import DynamicWidgetKit
import DynamicWidgetPreview
import SwiftUI

struct Library: View {
    @Environment(\.scenePhase) private var phase
    @State private var documents: [WidgetDocument] = []
    @State private var snapshot: CatalogSnapshot?
    @State private var busy = false
    @State private var permissions = false
    @State private var error: String?
    @State private var renaming: WidgetDocument?
    @State private var title = ""
    @State private var removing: WidgetDocument?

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
                                    Text("Preview and edit").font(.caption).foregroundStyle(.secondary)
                                }
                            }.padding(.vertical, 4)
                        }.swipeActions {
                            Button("Remove", role: .destructive) { removing = document }
                            Button("Duplicate") { duplicate(document) }.tint(.indigo)
                            Button("Rename") { title = document.title; renaming = document }.tint(.orange)
                        }.contextMenu {
                            Button("Rename", systemImage: "pencil") { title = document.title; renaming = document }
                            Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(document) }
                            Button("Remove", systemImage: "trash", role: .destructive) { removing = document }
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
                Button("Permissions", systemImage: "checklist") { permissions = true }
            }
            .navigationDestination(for: String.self) { id in
                if let document = documents.first(where: { $0.id == id }) {
                    PreviewScreen(document: document) { reload() }
                }
            }
            .onAppear {
                reload()
                if snapshot?.page == nil { navigate(.reload) }
            }
            .onChange(of: phase) { _, value in if value == .active { reload() } }
            .sheet(isPresented: $permissions) { Permissions { permissions = false } }
            .alert("Rename widget", isPresented: presenting($renaming)) {
                TextField("Title", text: $title)
                Button("Save") {
                    if let doc = renaming { edit { try $0.rename(id: doc.id, title: title) } }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Remove widget and its saved state?", isPresented: presenting($removing)) {
                Button("Remove", role: .destructive) {
                    if let doc = removing { edit { try $0.remove(id: doc.id) } }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Unable to complete", isPresented: presenting($error)) {
                Button("OK") {}
            } message: { Text(error ?? "") }
        }
    }

    private func presenting<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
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
                Button(status) {
                    busy = true
                    Task {
                        defer { busy = false; reload() }
                        do { try await Demo.download(key: item.id, revision: item.revision) }
                        catch { self.error = error.localizedDescription }
                    }
                }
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
        Task {
            defer { busy = false; reload(); Demo.reload() }
            try? await Demo.catalog().navigate(direction)
        }
    }

    private func reload() {
        do {
            documents = try Demo.store().documents()
            snapshot = try Demo.catalog().snapshot()
        } catch { self.error = error.localizedDescription }
    }

    private func edit(_ body: (WidgetStore) throws -> Void) {
        do {
            try body(Demo.store())
            Demo.reload()
            reload()
        } catch { self.error = error.localizedDescription }
    }

    private func duplicate(_ document: WidgetDocument) {
        edit { _ = try $0.duplicate(id: document.id) }
    }
}

private struct PreviewScreen: View {
    @Environment(\.dismiss) private var dismiss
    @State var document: WidgetDocument
    let saved: () -> Void

    var body: some View {
        WidgetPreview(document: document, station: { try await StationLookup.nearest() }) { state in
            _ = try Demo.host().save(state, for: document)
            Demo.reload()
            saved()
            dismiss()
        }
        .navigationTitle(document.title)
        .background(Color(.systemGroupedBackground))
    }
}
