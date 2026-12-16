import OpenUILang

/// The renderer's generated spec and function implementations, usable without importing SwiftUI.
public struct WidgetLanguage: Sendable {
    public let library: Library

    public init(specJSON: String, functions: [String: LibraryFunction]) throws {
        library = try Library(json: LangText(specJSON), functions: functions)
    }
}
