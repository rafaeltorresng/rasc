import RascCore
import Foundation

/// Home weekly-look preferences. Stores note ids and a section flag only — never text.
struct HomeReturnStore {
    static let dismissedIDsKey = "homeReturnDismissedNoteIDs"
    static let sectionHiddenKey = "homeReturnSectionHidden"
    /// Oldest ids fall off the front once a newer dismissal would pass this.
    static let dismissedIDLimit = 100

    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    var isSectionHidden: Bool {
        userDefaults.bool(forKey: Self.sectionHiddenKey)
    }

    func hideSection() {
        userDefaults.set(true, forKey: Self.sectionHiddenKey)
    }

    /// Clears `homeReturnSectionHidden` so the weekly section can appear again.
    func showSection() {
        userDefaults.removeObject(forKey: Self.sectionHiddenKey)
    }

    func dismissedNoteIDs() -> Set<UUID> {
        Set(orderedDismissedNoteIDs())
    }

    /// A dismissed id stays dismissed until it is the oldest past the cap.
    /// The stored values are UUID strings in dismissal order, never note text.
    func dismiss(noteID: UUID) {
        var ids = orderedDismissedNoteIDs()
        if ids.contains(noteID) { return }
        ids.append(noteID)
        if ids.count > Self.dismissedIDLimit {
            ids.removeFirst(ids.count - Self.dismissedIDLimit)
        }
        userDefaults.set(ids.map(\.uuidString), forKey: Self.dismissedIDsKey)
    }

    private func orderedDismissedNoteIDs() -> [UUID] {
        let raw = userDefaults.stringArray(forKey: Self.dismissedIDsKey) ?? []
        var seen = Set<UUID>()
        var ordered: [UUID] = []
        for id in raw.compactMap(UUID.init(uuidString:)) where seen.insert(id).inserted {
            ordered.append(id)
        }
        return ordered
    }
}
