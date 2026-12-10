import RascCore
import Foundation

/// Thoughts that were never Kept and are older than a week.
/// A note created at exactly seven 24-hour days is still too new.
enum HomeReturnSelection {
    static let minimumAge: TimeInterval = 7 * 24 * 60 * 60
    static let visibleLimit = 5

    static func select(
        from notes: [Note],
        dismissedIDs: Set<UUID> = [],
        now: Date,
        limit: Int = visibleLimit
    ) -> [Note] {
        let cutoff = now.addingTimeInterval(-minimumAge)
        let eligible = notes.filter { note in
            note.deletedAt == nil
                && !note.isKept
                && note.createdAt < cutoff
                && !dismissedIDs.contains(note.id)
        }
        let ordered = eligible.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt < rhs.createdAt
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        return Array(ordered.prefix(max(0, limit)))
    }
}
