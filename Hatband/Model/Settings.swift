import Foundation

/// User settings, stored in the owner blob.
nonisolated struct Settings: Hashable, Sendable {
    var appLock = true
    var includeInBackup = false
    var homeWidget = false
    var showNameOnLockScreen = true
    var alwaysOnQR = false
    var durationMinutes = 120
    var lastPersonaID: [UInt8]?
    /// The seed, the persona-index counter and the owner blob kept in iCloud
    /// Keychain as the `identity` item. Off unless the user turns it on.
    var iCloudKeychainIdentity = false
    /// Whether the user has been asked how Hatband should move to a new
    /// phone: at onboarding, or by the one-time sheet a 1.0 owner sees after
    /// updating. Stored as the presence of settings key 7, which 1.0 never
    /// wrote, so a blob from before 1.1 reads as not asked.
    var askedAboutChangingPhones = false
    /// When an export was last created on this phone, in whole seconds.
    var lastExport: Date?
    /// Event mode: while set, each card saved has this place and tag filled
    /// in, both still editable. Settings key 8.
    var activeEvent: ActiveEvent?
}

/// An event the user is at: the place label a meeting gets, and the tag.
nonisolated struct ActiveEvent: Hashable, Sendable {
    var label: String
    var tag: String
}
