import CryptoKit
import Foundation
import HatbandCore

/// Moving to a new phone, and getting out when the seed did not come along.
///
/// Two ways across, both off until the user turns them on:
///
/// - **Include in backup.** The store, the database key, the seed and the
///   persona-index counter go into iCloud and encrypted computer backups, and
///   come back when one is restored (or with Quick Start). Everything arrives.
/// - **Keep my identity in iCloud Keychain.** One synchronizable item,
///   `identity`: an `ExportBundle` with no people — the seed, the owner blob
///   (profile, personas with their key indices, settings) and the counter.
///   Syncing the seed alone would be useless: a persona recreated by hand
///   gets a new index, so a new key, and everyone who has the card sees a key
///   change. People never sync.
///
/// The seed and the counter keep their own items, on this phone or in its
/// backups, and those are what this phone signs with. The synced item is a
/// copy, so another iPhone on the same Apple Account that puts its own
/// identity there can never change the keys this one signs with; this phone
/// overwrites or deletes the copy only when it knows the copy is its own.
extension AppModel {
    /// The identity iCloud Keychain holds, decoded, as onboarding offers it.
    nonisolated struct SyncedIdentity: Equatable, Sendable {
        var bundle: ExportBundle
        var profile: Profile
        var personas: [Persona]
        var settings: Settings

        var name: String {
            profile.name ?? String(localized: "your card")
        }
    }

    /// iCloud Keychain holds a different identity: another phone's, or one
    /// this phone has since replaced. Turning the option on would overwrite
    /// it, so the caller asks first and calls again with `replacingOther`.
    nonisolated struct SyncedIdentityConflict: Error, Equatable, Sendable {
        var name: String?
    }

    // MARK: - The synced copy

    /// What the `identity` item holds for this phone now. Throws until the
    /// seed and the counter have both been read: a copy without the counter
    /// would let a restore reuse an index a deleted persona held.
    func syncedIdentityBundle() throws -> ExportBundle {
        let seed = try identity().seed
        let owner = OwnerCodec.encode(profile: profile, personas: personas, settings: settings)
        return ExportBundle(seed: seed, owner: owner, people: [], nextKeyIndex: try nextPersonaIndex())
    }

    func writeSyncedIdentity() throws {
        let bytes = ExportBundle.encode(try syncedIdentityBundle())
        try keys.write(KeyName.identity, Data(bytes), access: .iCloudKeychain)
    }

    /// The item's bytes; nil when absent or unreadable.
    func readSyncedIdentityBytes() async -> Data? {
        do {
            return try await keys.read(KeyName.identity, prompt: nil)
        } catch {
            Log.failure("read identity", error)
            return nil
        }
    }

    /// Decoded, with the owner it carries; nil when absent, unreadable or
    /// damaged.
    func readSyncedIdentity() async -> SyncedIdentity? {
        guard let data = await readSyncedIdentityBytes() else { return nil }
        do {
            let bundle = try ExportBundle.decode(Array(data))
            let owner = try OwnerCodec.decode(bundle.owner)
            return SyncedIdentity(bundle: bundle, profile: owner.profile, personas: owner.personas,
                                  settings: owner.settings)
        } catch {
            Log.failure("decode identity", error)
            return nil
        }
    }

    /// With the option on: claims the item when it is absent or holds this
    /// seed, and rewrites it when it differs from what is here; leaves it
    /// alone, and says so in `syncedIdentityConflict`, when it holds another.
    func refreshSyncedIdentity() async {
        guard settings.iCloudKeychainIdentity, let seed = signingIdentity?.seed else { return }
        let data = await readSyncedIdentityBytes()
        if let data, let stored = try? ExportBundle.decode(Array(data)), stored.seed != seed {
            ownsSyncedIdentity = false
            syncedIdentityConflict = SyncedIdentityConflict(name: (try? OwnerCodec.decode(stored.owner))?.profile.name)
            return
        }
        ownsSyncedIdentity = true
        syncedIdentityConflict = nil
        do {
            let current = Data(ExportBundle.encode(try syncedIdentityBundle()))
            if data != current {
                try keys.write(KeyName.identity, current, access: .iCloudKeychain)
            }
        } catch {
            Log.failure("write identity", error)
        }
    }

    /// Turns the option on or off. On writes the copy at once and fails
    /// loudly; a copy of another identity throws `SyncedIdentityConflict`
    /// unless `replacingOther`. Off deletes the copy from iCloud Keychain on
    /// every device, but only when it is this phone's.
    func setICloudKeychainIdentity(_ on: Bool, replacingOther: Bool = false) async throws {
        let previous = (settings, ownsSyncedIdentity, syncedIdentityConflict)
        do {
            let seed = try identity().seed
            let data = await readSyncedIdentityBytes()
            let stored = data.flatMap { try? ExportBundle.decode(Array($0)) }
            let theirs = stored.map { $0.seed != seed } ?? false
            if on {
                if theirs, !replacingOther {
                    let name = stored.flatMap { try? OwnerCodec.decode($0.owner) }?.profile.name
                    throw SyncedIdentityConflict(name: name)
                }
                settings.iCloudKeychainIdentity = true
                settings.askedAboutChangingPhones = true
                try writeSyncedIdentity()
                ownsSyncedIdentity = true
                syncedIdentityConflict = nil
                try saveOwnerRecord()
            } else {
                if data != nil, !theirs {
                    try keys.delete(KeyName.identity)
                }
                settings.iCloudKeychainIdentity = false
                settings.askedAboutChangingPhones = true
                ownsSyncedIdentity = false
                syncedIdentityConflict = nil
                try saveOwnerRecord()
            }
        } catch let conflict as SyncedIdentityConflict {
            throw conflict
        } catch {
            (settings, ownsSyncedIdentity, syncedIdentityConflict) = previous
            throw AppError(error)
        }
    }

    /// The one-time sheet, answered: remembered in the owner blob.
    func dismissChangingPhonesPrompt() {
        changingPhonesPrompt = false
        guard !settings.askedAboutChangingPhones else { return }
        settings.askedAboutChangingPhones = true
        do {
            try saveOwner()
        } catch {
            self.error = AppError(error)
            Log.failure("save asked", error)
        }
    }

    // MARK: - A new phone

    /// Onboarding: what iCloud Keychain holds, if anything, to offer as
    /// "Continue as".
    func lookForSyncedIdentity() async {
        syncedIdentity = await readSyncedIdentity()
    }

    /// The seed, the counter and the owner from iCloud Keychain, with a fresh
    /// database key and no people: those come only from a backup or an
    /// export. Every persona keeps its index, so every card keeps its key.
    func continueAsSyncedIdentity() throws {
        guard phase == .onboarding, let synced = syncedIdentity else {
            throw AppError.storage(String(localized: "There is no identity in iCloud Keychain to continue as."))
        }
        _ = try restore(seed: synced.bundle.seed, owner: (synced.profile, synced.personas, synced.settings),
                        people: [], nextKeyIndex: synced.bundle.nextKeyIndex)
    }

    // MARK: - Recovery

    /// Whether two persona lists belong to one identity. Persona ids are
    /// eight random bytes, so one in common is proof enough; the keys
    /// themselves cannot be compared without the seed that is missing.
    nonisolated static func sameIdentity(_ a: [Persona], _ b: [Persona]) -> Bool {
        !Set(a.map { $0.id }).isDisjoint(with: b.map { $0.id })
    }

    /// The owner is here and the seed is not: takes the seed from iCloud
    /// Keychain when the identity there is this owner's. False otherwise.
    func recoverIdentityFromICloudKeychain() async -> Bool {
        guard let synced = await readSyncedIdentity(), AppModel.sameIdentity(personas, synced.personas) else {
            return false
        }
        do {
            try adoptIdentity(seed: synced.bundle.seed, personas: synced.personas,
                              nextKeyIndex: synced.bundle.nextKeyIndex)
            ownsSyncedIdentity = true
            Log.event("identity from iCloud Keychain")
            return true
        } catch {
            Log.failure("adopt identity", error)
            return false
        }
    }

    /// Writes `seed` as this phone's, merges `imported` personas into the
    /// owner's by id (same seed, so a persona keeps its index and its key),
    /// and raises the counter past both.
    func adoptIdentity(seed: [UInt8], personas imported: [Persona], nextKeyIndex: UInt32?) throws {
        let identity = try Identity(seed: seed)
        let held = personaIndexKnown ? (personaIndexCounter ?? 0) : 0
        let merged = BackupMerge.personas(local: personas, imported: imported,
                                          nextKeyIndex: max(nextKeyIndex ?? 0, held), sameSeed: true)
        try keys.write(KeyName.seed, Data(seed), access: .seed(includeInBackup: settings.includeInBackup))
        signingIdentity = identity
        seedAbsent = false
        personas = merged.personas
        try storePersonaIndex(merged.nextKeyIndex)
        try saveOwnerRecord()
    }

    /// The recovery screen's "Check again": the seed, then iCloud Keychain.
    func checkRecoveryAgain() async {
        guard phase == .recovery else { return }
        await loadKeychainState()
        if signingIdentity != nil {
            await leaveRecovery()
        } else if seedAbsent, await recoverIdentityFromICloudKeychain() {
            await leaveRecovery()
        }
    }

    /// An export of this identity, imported while the seed is missing: its
    /// seed becomes this phone's, its personas merge by id, and its people
    /// merge into what is here. When the database key is gone too, the rows
    /// it sealed are unreadable for good, and the export's people take their
    /// place. Refused for an export of another identity: merged, its seed
    /// would sign this owner's personas under keys their contacts never saw.
    func recover(_ bundle: ExportBundle, owner: (profile: Profile, personas: [Persona], settings: Settings),
                 people imported: [Person]) async throws -> ImportSummary {
        guard phase == .recovery else { throw AppError.storage(String(localized: "Nothing to recover.")) }
        guard AppModel.sameIdentity(personas, owner.personas) else {
            throw AppError.refused(String(localized: "This export holds a different identity from the card on this iPhone. Start a new identity here, then merge the export from Settings."))
        }
        try adoptIdentity(seed: bundle.seed, personas: owner.personas, nextKeyIndex: bundle.nextKeyIndex)
        await leaveRecovery()
        if dbKey == nil, await !unlock() {
            guard databaseKeyMissing else { throw error ?? AppError.cancelled }
            error = nil
            try discardUnreadablePeople()
        }
        return try await mergeImported(seed: bundle.seed, owner: owner, people: imported,
                                       nextKeyIndex: bundle.nextKeyIndex)
    }

    /// The recovery screen's other door: a new seed, the same personas
    /// (names, fields, colours, indices) and the same people. Every card is
    /// now signed by a key no contact has seen, so each sees a key change on
    /// the next card they scan.
    func startNewIdentity() async throws {
        guard phase == .recovery else { return }
        do {
            let identity = Identity.generate()
            try keys.write(KeyName.seed, Data(identity.seed), access: .seed(includeInBackup: settings.includeInBackup))
            signingIdentity = identity
            seedAbsent = false
            let held = personaIndexKnown ? (personaIndexCounter ?? 0) : 0
            try storePersonaIndex(max(held, BackupMerge.nextKeyIndex(after: personas)))
            try saveOwnerRecord()
        } catch {
            throw AppError(error)
        }
        Log.event("new identity")
        await leaveRecovery()
    }

    /// Writes a fresh database key and removes the rows the missing one
    /// sealed. Only when the key read found nothing: while it exists, an
    /// unreadable row stays, in case the fault is elsewhere.
    func discardUnreadablePeople() throws {
        guard databaseKeyMissing else {
            throw AppError.storage(String(localized: "The people stored here can still be opened."))
        }
        do {
            let key = SymmetricKey(size: .bits256)
            let keyData = key.withUnsafeBytes { Data($0) }
            try keys.write(KeyName.database, keyData,
                           access: .database(appLock: settings.appLock, includeInBackup: settings.includeInBackup))
            if let store {
                for record in try store.people() {
                    store.delete(record)
                }
                try store.save()
                store.reassertProtection()
            }
            dbKey = key
            people = []
            unreadablePeople = []
            databaseKeyMissing = false
            locked = false
        } catch {
            throw AppError(error)
        }
        Log.event("discarded unreadable people")
    }

    private func leaveRecovery() async {
        await enterReady()
        refreshFeeds()
        performDeferredOpen()
    }
}
