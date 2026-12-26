import RascCore
import Foundation

struct HomeBrowseGroup: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case kept
        case temporal(HomeTemporalSection)
    }

    let kind: Kind
    let notes: [Note]

    var id: String {
        switch kind {
        case .kept:
            "kept"
        case let .temporal(section):
            section.rawValue
        }
    }

    var sectionTitle: String {
        switch kind {
        case .kept:
            String(localized: "Kept", comment: "Kept is a product name; do not translate")
        case let .temporal(section):
            section.title
        }
    }
}

/// One Home section with everything its row needs to draw. SwiftUI can redraw a row after
/// the list got shorter, so a row must never look up its neighbor by position.
struct HomeListSection: Identifiable, Equatable, Sendable {
    let group: HomeBrowseGroup
    let followsKept: Bool

    var id: String { group.id }

    static func sections(for groups: [HomeBrowseGroup]) -> [HomeListSection] {
        var previous: HomeBrowseGroup.Kind?
        return groups.map { group in
            defer { previous = group.kind }
            return HomeListSection(group: group, followsKept: previous == .kept && group.kind != .kept)
        }
    }
}

enum HomeLifecycleGrouping {
    static let keptSectionLimit = 12

    /// The date a row shows and is sorted by. Kept thoughts go by when they were kept, meetings by when they were held.
    static func date(of note: Note) -> Date {
        note.origin == .meeting ? note.listDate : note.keptAt ?? note.listDate
    }

    static func browseGroups(
        from notes: [Note],
        calendar: Calendar,
        now: Date
    ) -> [HomeBrowseGroup] {
        let keptNotes = notes
            .filter(\.isKept)
            .sorted { lhs, rhs in
                let lhsDate = date(of: lhs)
                let rhsDate = date(of: rhs)
                if lhsDate == rhsDate {
                    return lhs.id.uuidString > rhs.id.uuidString
                }
                return lhsDate > rhsDate
            }

        let unfinishedNotes = notes.filter { !$0.isKept }
        let temporalGroups = HomeTemporalGrouping.groups(
            from: unfinishedNotes,
            calendar: calendar,
            now: now
        )

        var groups: [HomeBrowseGroup] = []
        if !keptNotes.isEmpty {
            groups.append(
                HomeBrowseGroup(
                    kind: .kept,
                    notes: keptNotes
                )
            )
        }
        groups.append(contentsOf: temporalGroups.map {
            HomeBrowseGroup(kind: .temporal($0.section), notes: $0.notes)
        })
        return groups
    }
}
