import Foundation

/// An immutable downloaded program: a manifest and its three files.
public struct WidgetProgram: Codable, Hashable, Sendable {
    /// The version of the component library in `ComponentLibrary` that this build renders.
    public static let libraryVersion = 3
    public static let languageVersion = "1.3"

    public enum Family: String, Codable, Hashable, Sendable, CaseIterable {
        case small, medium, large
    }

    public struct Files: Codable, Hashable, Sendable {
        public var layout: String
        public var actions: String
        public var state: WidgetState

        public init(layout: String, actions: String = "", state: WidgetState = [:]) {
            self.layout = layout
            self.actions = actions
            self.state = state
        }

        private enum CodingKeys: String, CodingKey {
            case layout = "layout.openui"
            case actions = "actions.js"
            case state = "state.json"
        }
    }

    /// Size limits in bytes, checked when a runtime is created for the program.
    public enum Limit {
        public static let layout = 32 * 1024
        public static let actions = 128 * 1024
        public static let state = 64 * 1024
        public static let bundle = 256 * 1024
    }

    public var programKey: String
    public var revision: Int
    public var title: String
    public var summary: String
    /// The names of the host capabilities that `actions.js` may call, such as `location`.
    public var permissions: [String]
    /// The exact lowercase hosts that `fetch` may reach.
    public var network: [String]
    public var families: [Family]
    /// The `actions.js` function that the host runs to refresh state on a timeline reload.
    public var refresh: String?
    public var libraryVersion: Int
    public var languageVersion: String
    public var files: Files

    public init(programKey: String, revision: Int, title: String, summary: String = "",
                permissions: [String] = [], network: [String] = [], families: [Family] = Family.allCases,
                refresh: String? = nil, libraryVersion: Int = WidgetProgram.libraryVersion,
                languageVersion: String = WidgetProgram.languageVersion, files: Files) {
        self.programKey = programKey
        self.revision = revision
        self.title = title
        self.summary = summary
        self.permissions = permissions
        self.network = network
        self.families = families
        self.refresh = refresh
        self.libraryVersion = libraryVersion
        self.languageVersion = languageVersion
        self.files = files
    }
}

/// An installed program together with one set of saved values.
public struct WidgetDocument: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let program: WidgetProgram
    public let state: WidgetState
    /// Incremented on every save. A save succeeds only against the version it read.
    public let stateVersion: Int
    public let updatedAt: Date

    public init(id: String, title: String, program: WidgetProgram, state: WidgetState,
                stateVersion: Int, updatedAt: Date) {
        self.id = id
        self.title = title
        self.program = program
        self.state = state
        self.stateVersion = stateVersion
        self.updatedAt = updatedAt
    }
}

/// One `@Execute(function, args)` step for the host to run in `actions.js`.
public struct ScriptCall: Hashable, Sendable {
    public let function: String
    public let arguments: JSONValue

    public init(function: String, arguments: JSONValue = .object([:])) {
        self.function = function
        self.arguments = arguments
    }
}

/// Every failure the package reports. Hosts decide how to word them for people.
public enum WidgetError: Error, Hashable, Sendable {
    /// The manifest names a library, language, family, host or size this build does not support.
    case unsupportedProgram(String)
    /// `layout.openui` does not parse, evaluate, or resolve to valid components.
    case invalidLayout(String)
    /// Values do not match the layout's declared state variables, or exceed the state limit.
    case invalidState
    /// The action is not in the rendered layout, is disabled, or uses an unsupported step.
    case unknownAction
    /// `actions.js` threw, returned something other than state, or names a missing function.
    case script(String)
    case scriptTimeout
    /// The program asked for a host, method or capability that its manifest does not grant.
    case denied(String)
    case missingDocument
    /// The document, its revision or its values changed since they were read.
    case conflict
    /// SQLite reported the given result code.
    case storage(Int32)
    /// The database was written by a newer version of the package.
    case newerStorage
    /// A catalog response or bundle could not be fetched or verified.
    case download(String)
}

extension WidgetError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unsupportedProgram(let reason): "Unsupported widget program: \(reason)"
        case .invalidLayout(let reason): reason
        case .invalidState: "The widget's saved values do not match its layout."
        case .unknownAction: "This action is unavailable."
        case .script(let reason): reason
        case .scriptTimeout: "The action took too long."
        case .denied(let reason): reason
        case .missingDocument: "This widget is no longer installed."
        case .conflict: "The widget changed. Try again."
        case .storage: "Widget storage is unavailable."
        case .newerStorage: "Widget storage was created by a newer version."
        case .download(let reason): reason
        }
    }
}
