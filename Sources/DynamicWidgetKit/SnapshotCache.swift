import DynamicWidgetCore
import Foundation
import OpenUI

/// Reuse a prepared tree (and its node IDs) across SwiftUI body evaluations.
/// This reference is held in State, but changes to its contents never invalidate the view.
@MainActor
final class SnapshotCache {
    struct Key: Equatable {
        let source: String
        let digest: String
        let family: WidgetProgram.Family
        // The persisted state digest excludes the injected $now, which changes between entries.
        let now: Date
    }

    private var entry: (key: Key, snapshot: OpenUISnapshot)?

    func snapshot(key: Key, make: () throws -> OpenUISnapshot) rethrows -> OpenUISnapshot {
        if let entry, entry.key == key { return entry.snapshot }
        let snapshot = try make()
        entry = (key, snapshot)
        return snapshot
    }
}
