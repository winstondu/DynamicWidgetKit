import Foundation

public enum WidgetValue: Equatable, Codable, Sendable {
    case integer(Int)
    case boolean(Bool)
    case string(String)
    case null
}

public typealias WidgetState = [String: WidgetValue]

public struct WidgetProgram: Codable, Equatable, Sendable {
    public let programKey: String
    public let revision: Int
    public let title: String
    public let summary: String
    public let permissions: [String]
    public let families: [String]
    public let libraryVersion: Int
    public let languageVersion: String
    public let stateSchema: [String: String]
    public let source: String
}

public struct CatalogItem: Codable, Equatable, Sendable, Identifiable {
    public let programKey: String
    public let revision: Int
    public let title: String
    public let summary: String
    public let permissions: [String]
    public let families: [String]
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
}

public indirect enum WidgetNode: Equatable, Sendable {
    case stack([WidgetNode])
    case text(String)
    case subway(String)
    case metric(String, String)
    case progress(Double)
    case button(label: String, key: String, enabled: Bool)
}
