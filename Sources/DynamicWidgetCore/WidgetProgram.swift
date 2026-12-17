import Foundation

/// An immutable downloaded program: a manifest and its two files.
public struct WidgetProgram: Codable, Hashable, Sendable {
    /// The kit version this build runs: one number for its component library, its
    /// OpenUILang version, its JavaScript context and its bundle format. A program runs only when its
    /// `kitVersion` equals this. It continues the numbering of the former `libraryVersion` field.
    public static let kitVersion = 6

    public enum Family: String, Codable, Hashable, Sendable, CaseIterable {
        case small, medium, large
    }

    public struct Files: Codable, Hashable, Sendable {
        /// OpenUILang source. Its `$name = default` declarations are the program's initial state.
        public var layout: String
        public var actions: String

        public init(layout: String, actions: String = "") {
            self.layout = layout
            self.actions = actions
        }

        private enum CodingKeys: String, CodingKey {
            case layout = "layout.openui"
            case actions = "actions.js"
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
    /// The build of DynamicWidgetKit the program is written for; see `WidgetProgram.kitVersion`.
    public var kitVersion: Int
    public var files: Files

    public init(programKey: String, revision: Int, title: String, summary: String = "",
                permissions: [String] = [], network: [String] = [], families: [Family] = Family.allCases,
                refresh: String? = nil, kitVersion: Int = WidgetProgram.kitVersion, files: Files) {
        self.programKey = programKey
        self.revision = revision
        self.title = title
        self.summary = summary
        self.permissions = permissions
        self.network = network
        self.families = families
        self.refresh = refresh
        self.kitVersion = kitVersion
        self.files = files
    }

    private enum CodingKeys: String, CodingKey {
        case programKey, revision, title, summary, permissions, network, families, refresh, kitVersion, files
    }

    /// Programs stored by builds before the kit version carry `libraryVersion` instead, which the kit
    /// version continues. They still decode with that number as their kit version, so stored documents
    /// list; the runtime rejects them, as the last `libraryVersion` was 3.
    private enum LegacyCodingKeys: String, CodingKey {
        case libraryVersion
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        programKey = try container.decode(String.self, forKey: .programKey)
        revision = try container.decode(Int.self, forKey: .revision)
        title = try container.decode(String.self, forKey: .title)
        summary = try container.decode(String.self, forKey: .summary)
        permissions = try container.decode([String].self, forKey: .permissions)
        network = try container.decode([String].self, forKey: .network)
        families = try container.decode([Family].self, forKey: .families)
        refresh = try container.decodeIfPresent(String.self, forKey: .refresh)
        if let kitVersion = try container.decodeIfPresent(Int.self, forKey: .kitVersion) {
            self.kitVersion = kitVersion
        } else {
            kitVersion = try decoder.container(keyedBy: LegacyCodingKeys.self).decode(Int.self, forKey: .libraryVersion)
        }
        files = try container.decode(Files.self, forKey: .files)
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

/// One extra set of saved values for a document, kept for one placed widget when the store has
/// `perWidgetState`. A document's default values are not listed as an instance.
public struct WidgetInstance: Hashable, Sendable, Identifiable {
    public let document: String
    public let id: String
    /// 1 for the document's oldest instance, counting up, for titles such as "Counter 2".
    public let number: Int
    public let createdAt: Date
    public let updatedAt: Date

    /// The value to pass as a document id to read or save this instance.
    public var address: String { WidgetStore.address(document: document, instance: id) }

    public init(document: String, id: String, number: Int, createdAt: Date, updatedAt: Date) {
        self.document = document
        self.id = id
        self.number = number
        self.createdAt = createdAt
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
    /// The manifest names a kit version, family, host or size this build does not support.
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
