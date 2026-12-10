import Foundation

public struct ActiveNoteStore {
    static public let key = "activeNoteID"
    private static let initializedKey = "activeNoteStateInitialized"

    private let userDefaults: UserDefaults

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    public var hasEstablishedState: Bool {
        userDefaults.object(forKey: Self.key) != nil
            || userDefaults.bool(forKey: Self.initializedKey)
    }

    public var noteID: UUID? {
        get {
            userDefaults.string(forKey: Self.key).flatMap(UUID.init(uuidString:))
        }
        nonmutating set {
            userDefaults.set(true, forKey: Self.initializedKey)
            if let newValue {
                userDefaults.set(newValue.uuidString, forKey: Self.key)
            } else {
                userDefaults.removeObject(forKey: Self.key)
            }
        }
    }
}
