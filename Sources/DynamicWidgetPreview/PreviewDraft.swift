import DynamicWidgetKit
import Foundation
import Observation
import OpenUI
import struct OpenUILang.Library

extension OpenUIState {
    init(widgetState: WidgetState) throws {
        var object: [String: Any] = [:]
        for (key, value) in widgetState {
            switch value {
            case .integer(let number): object["$" + key] = number
            case .boolean(let flag): object["$" + key] = flag
            case .string(let text): object["$" + key] = text
            case .null: object["$" + key] = NSNull()
            }
        }
        // OpenUIState equality includes key order. Keep it stable across refreshes.
        let data = try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
        try self.init(json: String(decoding: data, as: UTF8.self))
    }

    func widgetState(schema: [String: String]) throws -> WidgetState {
        let snapshot = try OpenUIState(json: json)
        guard snapshot.keys.count == schema.count else { throw PreviewError.invalidState }
        var result: WidgetState = [:]
        for (key, type) in schema {
            guard let value = snapshot["$" + key] else { throw PreviewError.invalidState }
            if type == "integer", let number = value.numberValue,
               abs(number) <= 9_007_199_254_740_991, let integer = Int(exactly: number) {
                result[key] = .integer(integer)
            } else if type == "boolean", let flag = value.boolValue {
                result[key] = .boolean(flag)
            } else if type == "string", let text = value.stringValue, text.utf8.count <= 4096 {
                result[key] = .string(text)
            } else if type == "null", value.isNull {
                result[key] = .null
            } else {
                throw PreviewError.invalidState
            }
        }
        return result
    }
}

private enum PreviewError: LocalizedError {
    case invalidState
    case stationTooLarge

    var errorDescription: String? {
        switch self {
        case .invalidState: return "These values don’t match the widget. Reopen the preview to start over."
        case .stationTooLarge: return "The station details are too large. Try Refresh again."
        }
    }
}

@MainActor
@Observable
final class PreviewDraft {
    private let schema: [String: String]
    private var savedState: OpenUIState
    let allowsRefresh: Bool
    var isRefreshing = false
    var hasRenderErrors = false
    private(set) var errorMessage: String?
    private(set) var didSave = false
    var state: OpenUIState {
        didSet {
            errorMessage = nil
            didSave = false
        }
    }

    var canSave: Bool {
        !hasRenderErrors && !isRefreshing && state != savedState
    }

    init(program: WidgetProgram, state: WidgetState) throws {
        schema = program.stateSchema
        allowsRefresh = program.permissions.contains("location") && schema["station"] == "string"
        // OpenUIView hydrates missing values internally. Include them in the binding too,
        // so a native Refresh before the first OpenUI edit can save a complete snapshot.
        var hydrated = state
        if state.count < schema.count {
            let library = try Library(json: LangText(PreviewLibrary.library.specJSON))
            let defaults = library.parse(LangText(program.source)).stateDeclarations
            let declared = try OpenUIState(json: OpenUIValue(.object(defaults)).jsonString)
            hydrated = try declared.widgetState(schema: schema).merging(state) { _, saved in saved }
        }
        let initial = try OpenUIState(widgetState: hydrated)
        guard try initial.widgetState(schema: schema) == hydrated else { throw PreviewError.invalidState }
        self.state = initial
        savedState = initial
    }

    func refresh(using station: () async throws -> String) async {
        defer { isRefreshing = false }
        guard allowsRefresh, !Task.isCancelled else { return }
        errorMessage = nil
        didSave = false
        do {
            let value = try await station()
            try Task.checkCancellation()
            guard value.utf8.count <= 4096 else { throw PreviewError.stationTooLarge }
            var updated = try state.widgetState(schema: schema)
            updated["station"] = .string(value)
            state = try OpenUIState(widgetState: updated)
        } catch {
            if !Task.isCancelled { errorMessage = error.localizedDescription }
        }
    }

    func save(using onSave: (WidgetState) throws -> Void) {
        guard canSave else { return }
        do {
            try onSave(state.widgetState(schema: schema))
            savedState = state
            didSave = true
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
