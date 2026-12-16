import DynamicWidgetCore
import Foundation

/// A timeline entry's validated layout and initial OpenUI state for each supported family.
public struct DynamicWidget: Sendable {
    /// The installed document and program revision to which presses are addressed.
    public let documentID: String
    public let revision: Int
    /// OpenUI Lang source shared by every size.
    public let source: String
    /// Raw, dollar-prefixed values, including the injected family and timestamp.
    public let states: [WidgetProgram.Family: JSONValue]
    /// The entry date used both to draw and to evaluate a later press.
    public let now: Date
    /// Digest of the persisted state when this entry was prepared.
    public let stateDigest: String
    /// Set when the program cannot render.
    public let failure: String?
    /// The program declares permissions.
    public let sensitive: Bool

    /// Checks the document for all supported sizes before it enters the timeline.
    public init(document: WidgetDocument, now: Date = .now) {
        documentID = document.id
        revision = document.program.revision
        source = document.program.files.layout
        self.now = now
        stateDigest = WidgetRuntime.stateDigest(document.state)
        sensitive = !document.program.permissions.isEmpty
        do {
            let runtime = try WidgetRuntime(program: document.program, language: .kit())
            var states: [WidgetProgram.Family: JSONValue] = [:]
            for family in document.program.families {
                try runtime.check(state: document.state, family: family, now: now)
                states[family] = runtime.openUIState(document.state, family: family, now: now)
            }
            self.states = states
            failure = nil
        } catch {
            states = [:]
            failure = error.localizedDescription
        }
    }
}
