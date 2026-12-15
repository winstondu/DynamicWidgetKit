import DynamicWidgetKit
import OpenUI
import SwiftUI

public struct WidgetPreview: View {
    private let document: WidgetDocument
    private let station: () async throws -> String
    private let onSave: (WidgetState) throws -> Void

    public init(
        document: WidgetDocument,
        station: @escaping () async throws -> String,
        onSave: @escaping (WidgetState) throws -> Void
    ) {
        self.document = document
        self.station = station
        self.onSave = onSave
    }

    public var body: some View {
        PreviewEditor(document: document, station: station, onSave: onSave)
            .id(document.program.revision)
            .id(document.id)
    }
}

private struct PreviewEditor: View {
    let document: WidgetDocument
    let station: () async throws -> String
    let onSave: (WidgetState) throws -> Void
    @State private var draft: PreviewDraft?
    @State private var failedToRestore = false

    var body: some View {
        Group {
            if let draft {
                editor(draft)
            } else if failedToRestore {
                ContentUnavailableView(
                    "Preview unavailable", systemImage: "exclamationmark.triangle",
                    description: Text("The saved values don’t match this widget. Reopen it from your library.")
                )
            } else {
                ProgressView()
            }
        }
        .onAppear {
            guard draft == nil else { return }
            do {
                draft = try PreviewDraft(program: document.program, state: document.state)
            } catch {
                failedToRestore = true
            }
        }
    }

    private func editor(_ draft: PreviewDraft) -> some View {
        @Bindable var draft = draft
        return ScrollView {
            OpenUIView(document.program.source, isStreaming: false, state: $draft.state)
                .openUILibrary(PreviewLibrary.library)
                .onOpenUIError { draft.hasRenderErrors = !$0.isEmpty }
                .environment(draft)
                .disabled(draft.isRefreshing)
                .padding(20)
                .frame(maxWidth: 440)
                .background(.background, in: RoundedRectangle(cornerRadius: 28))
                .shadow(color: .black.opacity(0.08), radius: 14, y: 6)
                .padding(20)
                .frame(maxWidth: .infinity)
        }
        .background {
            LinearGradient(
                colors: [Color.accentColor.opacity(0.13), .clear],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        }
        .safeAreaInset(edge: .bottom) {
            saveFooter(draft)
        }
        .task(id: draft.isRefreshing) {
            if draft.isRefreshing {
                await draft.refresh(using: station)
            }
        }
    }

    private func saveFooter(_ draft: PreviewDraft) -> some View {
        VStack(spacing: 12) {
            if draft.hasRenderErrors {
                Label("This widget couldn’t render. Reopen the preview to try again.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            } else if let error = draft.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            } else {
                Text("Save to update every Display using this widget.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Button {
                draft.save(using: onSave)
            } label: {
                Group {
                    if draft.didSave {
                        Label("Saved", systemImage: "checkmark")
                    } else {
                        Text("Save")
                    }
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!draft.canSave)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 440)
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial)
    }
}
