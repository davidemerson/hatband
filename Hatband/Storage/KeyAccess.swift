import Foundation

/// The protection a Keychain item gets. `KeychainStore` maps it onto
/// Security constants; this half is pure.
///
/// Three ways an item can reach another phone, and only three: not at all
/// (`thisDeviceOnly`), in an encrypted backup or a phone-to-phone transfer
/// (neither flag), or through iCloud Keychain (`synchronizable`). A
/// synchronizable item can be neither of the other two — the Keychain
/// refuses a ThisDeviceOnly class for one, and an access control never
/// syncs — so the only synchronizable value is `iCloudKeychain`, and the
/// memberwise initialiser that could build another is private.
nonisolated struct KeyAccess: Equatable, Sendable {
    let thisDeviceOnly: Bool
    let userPresence: Bool
    let synchronizable: Bool

    /// Kept on this phone, or in its backups too; behind Face ID or the
    /// passcode with `userPresence`. Never synchronizable.
    init(thisDeviceOnly: Bool, userPresence: Bool) {
        self.init(thisDeviceOnly: thisDeviceOnly, userPresence: userPresence, synchronizable: false)
    }

    private init(thisDeviceOnly: Bool, userPresence: Bool, synchronizable: Bool) {
        self.thisDeviceOnly = thisDeviceOnly
        self.userPresence = userPresence
        self.synchronizable = synchronizable
    }

    /// The seed and the persona-index counter: never prompt; travel in
    /// backups when the user opts in. Before 1.1 the seed was ThisDeviceOnly
    /// whatever the setting said, so a restored backup brought the card and
    /// the people across and left the identity that signs the card behind.
    static func seed(includeInBackup: Bool) -> KeyAccess {
        KeyAccess(thisDeviceOnly: !includeInBackup, userPresence: false)
    }

    /// The database key: prompts when app lock is on; travels in backups
    /// only when the user opts in. Never synced: the people it opens stay
    /// off iCloud Keychain.
    static func database(appLock: Bool, includeInBackup: Bool) -> KeyAccess {
        KeyAccess(thisDeviceOnly: !includeInBackup, userPresence: appLock)
    }

    /// The `identity` item, when the user keeps their identity in iCloud
    /// Keychain: synced end to end encrypted, readable whenever the phone is
    /// unlocked, never prompting.
    static let iCloudKeychain = KeyAccess(thisDeviceOnly: false, userPresence: false, synchronizable: true)
}
