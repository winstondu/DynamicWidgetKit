import Foundation
import OpenUILang
import OpenUIExecute

public indirect enum JSON: Equatable, Codable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSON].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSON].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    var openUIValue: PropValue {
        switch self {
        case .null: .null
        case .bool(let value): .bool(value)
        case .number(let value): .number(value)
        case .string(let value): .string(value)
        case .array(let values): .list(values.map(\.openUIValue))
        case .object(let values): .record(values.map { ($0.key, $0.value.openUIValue) })
        }
    }

    init(_ value: PropValue) throws {
        switch value.kind {
        case .null: self = .null
        case .bool(let value): self = .bool(value)
        case .number(let value): self = .number(value)
        case .string(let value): self = .string(value.string)
        case .array(let value): self = .array(try value.items.map(JSON.init))
        case .object(let value):
            self = .object(try Dictionary(uniqueKeysWithValues: value.entries.map { ($0.key, try JSON($0.value)) }))
        case .element, .action, .binding: throw WidgetFailure.invalidDownload
        }
    }

    var executeJSON: OpenUIExecute.JSON {
        switch self {
        case .null: .null
        case .bool(let value): .bool(value)
        case .number(let value): .number(value)
        case .string(let value): .string(value)
        case .array(let values): .array(values.map(\.executeJSON))
        case .object(let values): .object(values.mapValues(\.executeJSON))
        }
    }

    init(executeJSON value: OpenUIExecute.JSON) throws {
        switch value {
        case .null: self = .null
        case .bool(let value): self = .bool(value)
        case .number(let value): self = .number(value)
        case .string(let value): self = .string(value)
        case .array(let values): self = .array(try values.map(JSON.init(executeJSON:)))
        case .object(let values): self = .object(try values.mapValues(JSON.init(executeJSON:)))
        }
    }
}

public typealias WidgetState = [String: JSON]

public struct WidgetProgram: Codable, Equatable, Sendable {
    public let programKey: String
    public let revision: Int
    public let title: String
    public let summary: String
    public let permissions: [String]
    public let network: [String]
    public let families: [String]
    public let refresh: String?
    public let libraryVersion: Int
    public let languageVersion: String
    public let layout: String
    public let actions: String
    public let initialState: WidgetState

    private enum CodingKeys: String, CodingKey {
        case programKey, revision, title, summary, permissions, network, families, refresh
        case libraryVersion, languageVersion, files
    }
    private enum FilesKeys: String, CodingKey {
        case layout = "layout.openui"
        case actions = "actions.js"
        case state = "state.json"
    }

    public init(programKey: String, revision: Int, title: String, summary: String, permissions: [String],
                network: [String] = [], families: [String], refresh: String? = nil,
                libraryVersion: Int = 2, languageVersion: String = "1.3",
                layout: String, actions: String, initialState: WidgetState) {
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
        self.layout = layout
        self.actions = actions
        self.initialState = initialState
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let files = try container.nestedContainer(keyedBy: FilesKeys.self, forKey: .files)
        programKey = try container.decode(String.self, forKey: .programKey)
        revision = try container.decode(Int.self, forKey: .revision)
        title = try container.decode(String.self, forKey: .title)
        summary = try container.decode(String.self, forKey: .summary)
        permissions = try container.decode([String].self, forKey: .permissions)
        network = try container.decode([String].self, forKey: .network)
        families = try container.decode([String].self, forKey: .families)
        refresh = try container.decodeIfPresent(String.self, forKey: .refresh)
        libraryVersion = try container.decode(Int.self, forKey: .libraryVersion)
        languageVersion = try container.decode(String.self, forKey: .languageVersion)
        layout = try files.decode(String.self, forKey: .layout)
        actions = try files.decode(String.self, forKey: .actions)
        initialState = try files.decode(WidgetState.self, forKey: .state)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(programKey, forKey: .programKey)
        try container.encode(revision, forKey: .revision)
        try container.encode(title, forKey: .title)
        try container.encode(summary, forKey: .summary)
        try container.encode(permissions, forKey: .permissions)
        try container.encode(network, forKey: .network)
        try container.encode(families, forKey: .families)
        try container.encodeIfPresent(refresh, forKey: .refresh)
        try container.encode(libraryVersion, forKey: .libraryVersion)
        try container.encode(languageVersion, forKey: .languageVersion)
        var files = container.nestedContainer(keyedBy: FilesKeys.self, forKey: .files)
        try files.encode(layout, forKey: .layout)
        try files.encode(actions, forKey: .actions)
        try files.encode(initialState, forKey: .state)
    }
}

public struct CatalogItem: Codable, Equatable, Sendable, Identifiable {
    public let programKey: String
    public let revision: Int
    public let title: String
    public let summary: String
    public let permissions: [String]
    public let network: [String]
    public let families: [String]
    public let refresh: String?
    public let libraryVersion: Int
    public let languageVersion: String
    public let digest: String
    public var id: String { programKey }
}

public struct CatalogPage: Codable, Equatable, Sendable {
    public let items: [CatalogItem]
    public let nextCursor: String?
    public let previousCursor: String?
    public let total: Int
}

public struct WidgetDocument: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let program: WidgetProgram
    public let state: WidgetState
    public let stateVersion: Int
    public let updatedAt: Date
}
