import RascCore
import Foundation

/// Home weekly-look preferences. Stores note ids and a section flag only — never text.
struct HomeReturnStore {
    static let dismissedIDsKey = "homeReturnDismissedNoteIDs"
    static let sectionHiddenKey = "homeReturnSectionHidden"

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

    func dismissedNoteIDs() -> Set<UUID> {
        let raw = userDefaults.stringArray(forKey: Self.dismissedIDsKey) ?? []
        return Set(raw.compactMap(UUID.init(uuidString:)))
    }

    /// A dismissed id stays dismissed. The stored value is the UUID string alone.
    func dismiss(noteID: UUID) {
        var ids = dismissedNoteIDs()
        ids.insert(noteID)
        userDefaults.set(ids.map(\.uuidString).sorted(), forKey: Self.dismissedIDsKey)
    }
}
