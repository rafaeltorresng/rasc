import AppKit
import Combine
import Observation

/// What the Edit menu can do right now: to the open thought when the Scratchpad is in front, or to the
/// selected one in Home. Nothing in front means nothing to act on, and the menu says so.
struct NoteMenuActions: Equatable {
    var keep = false
    var copy = false
    var share = false
    var discard = false

    static let none = Self()

    @MainActor
    static func scratchpad(_ session: ScratchpadSession) -> Self {
        guard session.canPerformThoughtCompletion else { return .none }
        let hasContent = session.hasPersistableContent
        return Self(
            keep: hasContent && !session.isActiveNoteKept,
            copy: hasContent,
            share: hasContent,
            discard: hasContent || session.isActiveNoteKept
        )
    }

    @MainActor
    static func home(_ session: HomeSession) -> Self {
        Self(
            keep: session.canPerform(.keep),
            copy: session.canPerform(.copy),
            discard: session.canPerform(.discard)
        )
    }
}

@MainActor
final class NoteMenuState: ObservableObject {
    @Published private(set) var actions = NoteMenuActions.none

    private let resolve: @MainActor () -> NoteMenuActions
    private var generation = 0
    private var windows: [AnyCancellable] = []

    init(resolve: @escaping @MainActor () -> NoteMenuActions) {
        self.resolve = resolve
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.refresh() }
                .store(in: &windows)
        }
        refresh()
    }

    func refresh() {
        generation += 1
        let current = generation
        let next = withObservationTracking(resolve) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.generation == current else { return }
                self.refresh()
            }
        }
        if next != actions { actions = next }
    }
}
