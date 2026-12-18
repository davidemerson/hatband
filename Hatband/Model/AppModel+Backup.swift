import CryptoKit
import Foundation
import HatbandCore

/// Export, import, the backup and app lock toggles, and erase.
extension AppModel {
    nonisolated enum ImportMode {
        case restore, merge
    }

    /// Restore: totals. Merge: personas added or replaced, people added or
    /// changed, encounters added, and people whose imported key differed
    /// from the local pin (which stays).
    nonisolated struct ImportSummary: Equatable {
        var personas: Int
        var people: Int
        var encounters: Int
        var keyChanges: Int
    }

    /// Test hook: PBKDF2 rounds for exports; the container's default in production.
    static var exportIterations = ExportContainer.defaultIterations

    static let protectionPrompt = String(localized: "Confirm the change to how the people you have scanned are protected.")

    /// An export picked in Files, from Settings or onboarding: the
    /// passphrase sheet comes up for it, or the alert says why it could not
    /// be read.
    func receivePickedExport(_ picked: Result<URL, any Error>) {
        do {
            pendingImport = try BoundedFile.readExport(picked)
        } catch {
            self.error = AppError(error)
        }
    }

    // MARK: - Export

    /// Seed, owner blob, every person body and the persona-index counter,
    /// sealed under the passphrase off the main actor. Unlocks first, so
    /// app lock prompts. Settings shows when this last ran.
    func exportData(passphrase: String) async throws -> Data {
        guard phase == .ready else { throw AppError.storage(String(localized: "Nothing to export yet.")) }
        _ = try await requireKey()
        // Recorded inside the export as well, so a phone restored from it says
        // when the copy it came from was made. Put back if sealing fails.
        let previousExport = settings.lastExport
        settings.lastExport = AppModel.wholeSecondsNow()
        let bundle: ExportBundle
        do {
            let seed = try identity().seed
            let owner = OwnerCodec.encode(profile: profile, personas: personas, settings: settings)
            let nextKeyIndex = try nextPersonaIndex()
            bundle = ExportBundle(seed: seed, owner: owner, people: people.map { PersonCodec.encode($0) },
                                  nextKeyIndex: nextKeyIndex)
        } catch {
            settings.lastExport = previousExport
            throw AppError(error)
        }
        let iterations = AppModel.exportIterations
        do {
            let sealed = try await Task.detached(priority: .userInitiated) {
                try ExportBundle.seal(bundle, passphrase: passphrase, iterations: iterations)
            }.value
            Log.event("export sealed")
            do {
                try saveOwner()
            } catch {
                Log.failure("save last export", error)
            }
            return Data(sealed)
        } catch {
            settings.lastExport = previousExport
            throw AppError(error)
        }
    }

    // MARK: - Import

    /// Opens the container off the main actor, then restores or merges; in
    /// `.recovery`, whichever was asked for, recovers the identity the
    /// export holds. Every error comes back as an `AppError`.
    func importData(_ data: Data, passphrase: String, mode: ImportMode) async throws -> ImportSummary {
        let container = Array(data)
        let bundle: ExportBundle
        do {
            bundle = try await Task.detached(priority: .userInitiated) {
                try ExportBundle.open(container, passphrase: passphrase)
            }.value
        } catch {
            throw AppError(error)
        }
        do {
            let owner = try OwnerCodec.decode(bundle.owner)
            let imported = try bundle.people.map { try PersonCodec.decode($0) }
            if phase == .recovery {
                return try await recover(bundle, owner: owner, people: imported)
            }
            switch mode {
            case .restore:
                return try restore(seed: bundle.seed, owner: owner, people: imported, nextKeyIndex: bundle.nextKeyIndex)
            case .merge:
                return try await mergeImported(seed: bundle.seed, owner: owner, people: imported,
                                               nextKeyIndex: bundle.nextKeyIndex)
            }
        } catch {
            throw AppError(error)
        }
    }

    /// Onto a fresh Hatband: the seed, a fresh database key and the
    /// persona-index counter go into the Keychain, the owner is replaced,
    /// every person is sealed under the new key, and the model comes up
    /// ready and unlocked. "Continue as" is this with no people.
    func restore(seed: [UInt8], owner: (profile: Profile, personas: [Persona], settings: Settings),
                 people imported: [Person], nextKeyIndex: UInt32?) throws -> ImportSummary {
        guard phase == .onboarding else {
            throw AppError.storage(String(localized: "Restore only into a fresh Hatband. Erase everything first, or merge instead."))
        }
        let identity = try Identity(seed: seed)
        let key = SymmetricKey(size: .bits256)
        let keyData = key.withUnsafeBytes { Data($0) }
        // Settings first: the seed and the counter follow its backup choice.
        settings = owner.settings
        try keys.write(KeyName.seed, Data(identity.seed), access: .seed(includeInBackup: settings.includeInBackup))
        signingIdentity = identity
        seedAbsent = false
        try keys.write(KeyName.database, keyData,
                       access: .database(appLock: settings.appLock, includeInBackup: settings.includeInBackup))
        // The counter travels with the seed, so an index a deleted persona
        // held is never derived again here; an older export starts past
        // the highest index it carries, and a counter left behind is kept.
        let carried = nextKeyIndex ?? BackupMerge.nextKeyIndex(after: owner.personas)
        let leftBehind = try storedPersonaIndex() ?? 0
        try storePersonaIndex(max(carried, leftBehind))
        profile = owner.profile
        personas = owner.personas
        selectedPersonaID = personas.first { $0.id == settings.lastPersonaID }?.id ?? personas.first?.id
        // iCloud Keychain's copy is this phone's to keep only if it holds this
        // seed or nothing: onboarding read it, and an export of one identity
        // never silently replaces a copy of another. The option can be turned
        // on again in Settings, which asks.
        ownsSyncedIdentity = syncedIdentity.map { $0.bundle.seed == seed } ?? true
        if !ownsSyncedIdentity {
            settings.iCloudKeychainIdentity = false
        }
        syncedIdentity = nil
        try saveOwner()
        let store = try openedStore()
        for record in try store.people() {
            store.delete(record)
        }
        for person in imported {
            store.insert(try sealedRecord(person, key: key))
        }
        try store.save()
        store.reassertProtection()
        // Not fatal, as in `load()`: everything above is committed under the
        // new key, and failing here once left the phone at onboarding, where
        // finishing it would abandon that key and every row it sealed.
        do {
            try store.setExcludedFromBackup(!settings.includeInBackup)
        } catch {
            Log.failure("excludeFromBackup", error)
        }
        dbKey = key
        people = imported
        locked = false
        phase = .ready
        changingPhonesPrompt = !settings.askedAboutChangingPhones
        refreshFeeds()
        performDeferredOpen()
        Log.event("restore")
        return ImportSummary(personas: personas.count, people: imported.count,
                             encounters: imported.reduce(0) { $0 + $1.encounters.count }, keyChanges: 0)
    }

    /// Into what is here: the local seed stays, personas and people merge
    /// by id (`BackupMerge`), the persona-index counter becomes the higher
    /// of the two, and everything is re-sealed under this device's key.
    /// Personas from another seed take fresh indices: theirs name no key
    /// under this one, and one may be an index a deleted persona held here.
    func mergeImported(seed: [UInt8], owner: (profile: Profile, personas: [Persona], settings: Settings),
                       people imported: [Person], nextKeyIndex: UInt32?) async throws -> ImportSummary {
        guard phase == .ready else { throw AppError.storage(String(localized: "Set up Hatband before merging an export.")) }
        let key = try await requireKey()
        let ownCounter = try nextPersonaIndex()
        let counter = max(ownCounter, nextKeyIndex ?? BackupMerge.nextKeyIndex(after: owner.personas))
        let sameSeed = try identity().seed == seed
        let personaResult = BackupMerge.personas(local: personas, imported: owner.personas, nextKeyIndex: counter,
                                                 sameSeed: sameSeed)
        // Whole seconds, as `PersonCodec` stores dates, so what is held in
        // memory equals what reloads.
        let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let peopleResult = BackupMerge.people(local: people, imported: imported, now: now)
        personas = personaResult.personas
        try storePersonaIndex(personaResult.nextKeyIndex)
        try saveOwner()
        let store = try openedStore()
        var records: [Data: PersonRecord] = [:]
        for record in try store.people() {
            records[record.personaID] = record
        }
        for person in peopleResult.people {
            let fresh = try sealedRecord(person, key: key)
            if let record = records[fresh.personaID] {
                record.sealed = fresh.sealed
                record.updatedAt = fresh.updatedAt
            } else {
                store.insert(fresh)
            }
        }
        try store.save()
        store.reassertProtection()
        people = peopleResult.people
        refreshFeeds()
        // A persona the export replaced may be the one on the Lock Screen.
        await updateSharingActivity()
        Log.event("merge")
        return ImportSummary(personas: personaResult.changed, people: peopleResult.added + peopleResult.updated,
                             encounters: peopleResult.encountersAdded, keyChanges: peopleResult.keyChanges)
    }

    // MARK: - Settings

    /// Reads the database key with a prompt and rewrites it under the new
    /// access, then persists the setting.
    func setAppLock(_ on: Bool) async throws {
        do {
            let data = try await readDatabaseKeyWithPrompt()
            try keys.write(KeyName.database, data, access: .database(appLock: on, includeInBackup: settings.includeInBackup))
            settings.appLock = on
            try saveOwner()
        } catch {
            throw AppError(error)
        }
    }

    /// As `setAppLock`, and the store follows the choice, and so do the
    /// seed and the persona-index counter: before 1.1 they stayed behind
    /// whatever this said, and a restored backup came up without its identity.
    /// A failure part way puts back what had already moved.
    func setIncludeInBackup(_ on: Bool) async throws {
        do {
            let data = try await readDatabaseKeyWithPrompt()
            let seed = Data(try identity().seed)
            let counter = try storedPersonaIndex()
            let appLock = settings.appLock
            let before = settings.includeInBackup
            try keys.write(KeyName.database, data, access: .database(appLock: appLock, includeInBackup: on))
            do {
                try keys.write(KeyName.seed, seed, access: .seed(includeInBackup: on))
                if let counter {
                    try keys.write(KeyName.personaIndex, AppModel.personaIndexData(counter),
                                   access: .seed(includeInBackup: on))
                }
            } catch {
                try? keys.write(KeyName.seed, seed, access: .seed(includeInBackup: before))
                try? keys.write(KeyName.database, data, access: .database(appLock: appLock, includeInBackup: before))
                throw error
            }
            settings.includeInBackup = on
            try saveOwner()
            try store?.setExcludedFromBackup(!on)
        } catch {
            throw AppError(error)
        }
    }

    func setHomeWidget(_ on: Bool) throws {
        settings.homeWidget = on
        do {
            try saveOwner()
        } catch {
            throw AppError(error)
        }
        // A card that will not fit the widget's compact form leaves the
        // setting on and the widget saying it is off, forever. Put the
        // setting back where the widget is and say why.
        if let failure = refreshWidget(), on {
            settings.homeWidget = false
            try? saveOwner()
            throw AppError(failure)
        }
    }

    // MARK: - Erase

    /// Keys first, so the sealed rows are unreadable even if the rest
    /// fails; then activities, the widget feed (and its reload), files
    /// left for the share sheet, the store and its directory. Ends at
    /// onboarding.
    func eraseEverything() async {
        // Keys failing is the one failure worth telling the reader about: the
        // promise that the rows are unreadable even if the rest fails is a
        // promise about these items. Each goes on its own, so one the Keychain
        // refuses does not keep the others; the first refusal is reported.
        // The iCloud Keychain copy goes too when it is this phone's, which
        // removes it from every device signed in to the account.
        var names = [KeyName.database, KeyName.seed, KeyName.personaIndex]
        if settings.iCloudKeychainIdentity, ownsSyncedIdentity {
            names.append(KeyName.identity)
        }
        var keyFailure: (any Error)?
        for name in names {
            do {
                try keys.delete(name)
            } catch {
                Log.failure("erase key", error)
                keyFailure = keyFailure ?? error
            }
        }
        await stopSharing()
        clearWidget()
        TransferredFiles.sweep()
        if let store {
            do {
                try store.erase()
            } catch {
                Log.failure("erase store", error)
            }
        }
        Diagnostics.removeAll()
        resetAfterErase()
        Log.event("erased")
        if let keyFailure {
            error = AppError(keyFailure)
        }
    }

    /// The only way out of `.storeUnavailable`. The store cannot be opened, so
    /// it cannot be erased through itself and `resetAfterErase` has no directory
    /// to take; the files have to go directly. Everything scanned is lost, which
    /// is why the screen says so before offering it — but the alternative was
    /// tapping "Try again" against a deterministic failure forever, or deleting
    /// the app, which loses the same data and the Keychain seed as well.
    func discardUnreadableStore() async {
        await eraseEverything()
        Store.removeDirectory()
        await load()
    }

    // MARK: - Private

    private func readDatabaseKeyWithPrompt() async throws -> Data {
        guard let data = try await keys.read(KeyName.database, prompt: AppModel.protectionPrompt) else {
            throw AppError.storage(String(localized: "No database key"))
        }
        return data
    }

    private func openedStore() throws -> Store {
        guard let store else { throw AppError.storage(String(localized: "The store is not open")) }
        return store
    }

    private func sealedRecord(_ person: Person, key: SymmetricKey) throws -> PersonRecord {
        let id = Data(person.personaID)
        let aad = Sealer.aad(domain: Sealer.personDomain, id: id)
        let sealed = try Sealer.seal(PersonCodec.encode(person), key: key, aad: aad)
        return PersonRecord(personaID: id, updatedAt: person.updatedAt, sealed: sealed)
    }
}
