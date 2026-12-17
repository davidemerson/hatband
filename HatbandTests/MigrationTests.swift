import Foundation
import HatbandCore
import Testing
@testable import Hatband

private let passphrase = "correct horse battery staple"

/// Moving to a new phone: what each way across carries, what a phone that
/// arrived without its seed can do, and an iCloud Keychain shared with
/// another phone. `MemoryKeyStore.newPhone(after:)` stands in for the
/// journey; the store, where it travels, is the same instance.
@MainActor struct MigrationTests {
    private let issuedDay: UInt32 = 2438

    private func profile(_ name: String) -> Profile {
        var profile = Profile()
        profile.name = name
        profile.email = "someone@example.ie"
        return profile
    }

    private func onboarded(_ name: String = "Leopold Bloom", appLock: Bool = false, includeInBackup: Bool = false,
                           iCloudKeychain: Bool = false) async throws -> (AppModel, MemoryKeyStore) {
        AppModel.exportIterations = ExportContainer.iterationRange.lowerBound
        let model = try AppModel.inMemory()
        await model.load()
        try model.finishOnboarding(profile: profile(name), appLock: appLock, includeInBackup: includeInBackup,
                                   iCloudKeychain: iCloudKeychain)
        return (model, try #require(model.keys as? MemoryKeyStore))
    }

    /// A cold launch over `keys` and `store`: the phone they describe. No
    /// store is a phone with nothing restored to it.
    private func launched(keys: MemoryKeyStore, store: Store? = nil) async throws -> AppModel {
        let opened = try store ?? Store.inMemory()
        let model = AppModel(keys: keys, makeStore: { opened })
        model.protectedDataAvailable = { true }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Widget-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        model.widgetDirectory = directory
        await model.load()
        return model
    }

    private func scanSomeone(into scanner: AppModel) async throws {
        let (sharer, _) = try await onboarded("Stephen Dedalus")
        let persona = try #require(sharer.personas.first)
        let card = CardBuilder.card(profile: sharer.profile, persona: persona, form: .fullQR, issuedDay: issuedDay)
        let signed = try card.signed(with: try sharer.identity().personaSigningKey(index: persona.keyIndex))
        try scanner.receive(text: HB1.url(for: signed), source: .scan)
        let review = try #require(scanner.pendingReview)
        try await scanner.save(review, fix: nil, label: "Martello tower", note: "", tags: [])
    }

    private func publicKeys(_ model: AppModel) throws -> [[UInt8]?] {
        try model.personas.map { try model.card(for: $0, form: .fullQR).publicKey }
    }

    private func synced(_ keys: MemoryKeyStore) throws -> (bundle: ExportBundle, owner: (profile: Profile, personas: [Persona], settings: Hatband.Settings))? {
        guard let item = keys.items[KeyName.identity] else { return nil }
        let bundle = try ExportBundle.decode(Array(item.data))
        return (bundle, try OwnerCodec.decode(bundle.owner))
    }

    /// The state 1.0 left after "Include in backup": everything but the
    /// seed and the counter could leave the phone.
    private func asOneZeroLeftIt(_ keys: MemoryKeyStore) throws {
        let seed = try #require(keys.items[KeyName.seed])
        keys.items[KeyName.seed] = (data: seed.data, access: .seed(includeInBackup: false))
        if let counter = keys.items[KeyName.personaIndex] {
            keys.items[KeyName.personaIndex] = (data: counter.data, access: .seed(includeInBackup: false))
        }
    }

    // MARK: - Include in backup

    /// With backup on, the seed and the counter travel with the store and
    /// the database key: the card arrives signed by the same keys, and the
    /// people open. Off again, all three stay behind.
    @Test func aBackupCarriesTheIdentityWhenAskedTo() async throws {
        let (old, keys) = try await onboarded()
        _ = try old.addPersona(label: "Work", alias: false)
        try await scanSomeone(into: old)
        try await old.setIncludeInBackup(true)
        #expect(keys.items[KeyName.seed]?.access == .seed(includeInBackup: true))
        #expect(keys.items[KeyName.personaIndex]?.access == .seed(includeInBackup: true))
        #expect(keys.items[KeyName.database]?.access == .database(appLock: false, includeInBackup: true))
        #expect(keys.items.values.allSatisfy { !$0.access.synchronizable })

        let phone = try await launched(keys: keys.newPhone(after: [.backup]), store: old.store)
        #expect(phone.phase == .ready)
        #expect(try phone.identity() == old.identity())
        #expect(try publicKeys(phone) == publicKeys(old))
        #expect(phone.people.count == 1)
        #expect(try phone.addPersona(label: "Club", alias: false).keyIndex == 2)

        try await old.setIncludeInBackup(false)
        #expect(keys.items[KeyName.seed]?.access == .seed(includeInBackup: false))
        #expect(keys.items[KeyName.personaIndex]?.access == .seed(includeInBackup: false))
        #expect(keys.newPhone(after: [.backup]).items.isEmpty)
    }

    @Test func onboardingAsksWhereTheKeysMayGo() async throws {
        let (model, keys) = try await onboarded(appLock: true, includeInBackup: true)
        #expect(keys.items[KeyName.seed]?.access == .seed(includeInBackup: true))
        #expect(keys.items[KeyName.database]?.access == .database(appLock: true, includeInBackup: true))
        #expect(model.settings.includeInBackup)
        #expect(model.settings.askedAboutChangingPhones)
        #expect(!model.changingPhonesPrompt)
        #expect(keys.items[KeyName.identity] == nil)
    }

    // MARK: - Recovery

    /// Bug 2: a backup that brought the owner and not the seed used to come
    /// up `.ready` with no identity — no card, no export, restore refused —
    /// with Erase the only way out. It is now `.recovery`.
    @Test func aBackupWithoutTheSeedIsRecoveryNotADeadEnd() async throws {
        let (old, keys) = try await onboarded()
        try await old.setIncludeInBackup(true)
        try asOneZeroLeftIt(keys)
        let phone = try await launched(keys: keys.newPhone(after: [.backup]), store: old.store)
        #expect(phone.phase == .recovery)
        #expect(phone.seedAbsent)
        #expect(phone.error == nil)
        // Still missing on the next activation: still recovery, not `.ready`.
        await phone.activate()
        #expect(phone.phase == .recovery)
    }

    /// "Start a new identity, keep my people": a new seed, the same personas
    /// and people, every card under a new key.
    @Test func aNewIdentityKeepsThePersonasAndThePeople() async throws {
        let (old, keys) = try await onboarded()
        _ = try old.addPersona(label: "Work", alias: false)
        try await scanSomeone(into: old)
        try await old.setIncludeInBackup(true)
        try asOneZeroLeftIt(keys)
        let phone = try await launched(keys: keys.newPhone(after: [.backup]), store: old.store)
        #expect(phone.phase == .recovery)

        try await phone.startNewIdentity()
        #expect(phone.phase == .ready)
        #expect(try phone.identity() != old.identity())
        #expect(phone.personas == old.personas)
        let before = try publicKeys(old)
        let after = try publicKeys(phone)
        #expect(after.allSatisfy { $0 != nil })
        #expect(zip(before, after).allSatisfy { $0 != $1 })
        #expect(phone.people.count == 1)
        #expect(try phone.storedPersonaIndex() == 2)
        let newKeys = try #require(phone.keys as? MemoryKeyStore)
        #expect(newKeys.items[KeyName.seed]?.access == .seed(includeInBackup: true))
    }

    /// "Restore from export" while the seed is missing: the export's seed
    /// becomes this phone's, so every card keeps its key, and its people
    /// join the ones the backup brought.
    @Test func anExportOfThisIdentityRecoversIt() async throws {
        let (old, keys) = try await onboarded()
        _ = try old.addPersona(label: "Work", alias: false)
        let data = try await old.exportData(passphrase: passphrase)
        try await scanSomeone(into: old)
        try await old.setIncludeInBackup(true)
        try asOneZeroLeftIt(keys)
        let phone = try await launched(keys: keys.newPhone(after: [.backup]), store: old.store)
        #expect(phone.phase == .recovery)

        _ = try await phone.importData(data, passphrase: passphrase, mode: .merge)
        #expect(phone.phase == .ready)
        #expect(try phone.identity() == old.identity())
        #expect(try publicKeys(phone) == publicKeys(old))
        #expect(phone.people.count == 1)
        #expect(try phone.addPersona(label: "Club", alias: false).keyIndex == 2)
    }

    /// The database key stayed behind too: the rows the backup brought can
    /// never open, and the export's people take their place.
    @Test func anExportRecoversThePeopleWhenTheKeyIsGoneToo() async throws {
        let (old, keys) = try await onboarded(appLock: true)
        try await scanSomeone(into: old)
        let data = try await old.exportData(passphrase: passphrase)
        let phone = try await launched(keys: keys.newPhone(after: []), store: old.store)
        #expect(phone.phase == .recovery)

        _ = try await phone.importData(data, passphrase: passphrase, mode: .restore)
        #expect(phone.phase == .ready)
        #expect(try phone.identity() == old.identity())
        #expect(!phone.locked)
        #expect(phone.people.count == 1)
        #expect(try phone.store?.people().count == 1)
        phone.lock()
        #expect(await phone.unlock())
        #expect(phone.people.count == 1)
    }

    /// An export of another identity would sign this owner's personas under
    /// keys their contacts never saw, so recovery refuses it.
    @Test func recoveryRefusesAnotherIdentitysExport() async throws {
        let (old, keys) = try await onboarded()
        try await old.setIncludeInBackup(true)
        try asOneZeroLeftIt(keys)
        let (stranger, _) = try await onboarded("Henry Flower")
        let data = try await stranger.exportData(passphrase: passphrase)
        let phone = try await launched(keys: keys.newPhone(after: [.backup]), store: old.store)

        await #expect(throws: AppError.self) {
            try await phone.importData(data, passphrase: passphrase, mode: .restore)
        }
        #expect(phone.phase == .recovery)
        #expect(phone.signingIdentity == nil)
        #expect(phone.personas == old.personas)
    }

    /// With the identity in iCloud Keychain as well, recovery needs no one:
    /// load finds it, sees it is this owner's, and comes up ready.
    @Test func recoveryTakesTheSyncedIdentityFirst() async throws {
        let (old, keys) = try await onboarded()
        try await old.setIncludeInBackup(true)
        try await old.setICloudKeychainIdentity(true)
        try asOneZeroLeftIt(keys)
        let phone = try await launched(keys: keys.newPhone(after: [.backup, .iCloudKeychain]), store: old.store)
        #expect(phone.phase == .ready)
        #expect(try phone.identity() == old.identity())
        #expect(try publicKeys(phone) == publicKeys(old))
    }

    // MARK: - iCloud Keychain

    /// One synchronizable item, holding the seed, the owner and the counter,
    /// and no people. A new phone offers to continue as it, and every card
    /// keeps its key.
    @Test func iCloudKeychainCarriesTheIdentityAndNoPeople() async throws {
        let (old, keys) = try await onboarded()
        _ = try old.addPersona(label: "Work", alias: false)
        try await scanSomeone(into: old)
        try await old.setICloudKeychainIdentity(true)
        let item = try #require(keys.items[KeyName.identity])
        #expect(item.access == .iCloudKeychain)
        #expect(keys.items.filter { $0.value.access.synchronizable }.map(\.key) == [KeyName.identity])
        let copy = try #require(try synced(keys))
        #expect(copy.bundle.people.isEmpty)
        #expect(copy.bundle.seed == (try old.identity().seed))
        #expect(copy.bundle.nextKeyIndex == 2)
        #expect(copy.owner.personas == old.personas)

        let phone = try await launched(keys: keys.newPhone(after: [.iCloudKeychain]))
        #expect(phone.phase == .onboarding)
        #expect(phone.syncedIdentity?.name == "Leopold Bloom")
        try phone.continueAsSyncedIdentity()
        #expect(phone.phase == .ready)
        #expect(try phone.identity() == old.identity())
        #expect(phone.personas == old.personas)
        #expect(try publicKeys(phone) == publicKeys(old))
        #expect(phone.people.isEmpty)
        #expect(phone.settings.iCloudKeychainIdentity)
        #expect(phone.ownsSyncedIdentity)
        #expect(try phone.addPersona(label: "Club", alias: false).keyIndex == 2)
        let newKeys = try #require(phone.keys as? MemoryKeyStore)
        #expect(newKeys.items[KeyName.seed]?.access.synchronizable == false)
    }

    /// The copy follows every owner save while the option is on.
    @Test func theSyncedCopyIsKeptCurrent() async throws {
        let (model, keys) = try await onboarded()
        try await model.setICloudKeychainIdentity(true)
        _ = try model.addPersona(label: "Work", alias: false)
        #expect(try synced(keys)?.owner.personas.count == 2)
        #expect(try synced(keys)?.bundle.nextKeyIndex == 2)
        var renamed = model.profile
        renamed.name = "Poldy"
        try await model.saveProfile(renamed)
        #expect(try synced(keys)?.owner.profile.name == "Poldy")
    }

    /// Off, or erased, the copy leaves iCloud Keychain.
    @Test func offAndEraseDeleteTheCopy() async throws {
        let (model, keys) = try await onboarded()
        try await model.setICloudKeychainIdentity(true)
        #expect(keys.items[KeyName.identity] != nil)
        try await model.setICloudKeychainIdentity(false)
        #expect(keys.items[KeyName.identity] == nil)
        #expect(!model.settings.iCloudKeychainIdentity)
        _ = try model.addPersona(label: "Work", alias: false)
        #expect(keys.items[KeyName.identity] == nil)

        try await model.setICloudKeychainIdentity(true)
        await model.eraseEverything()
        #expect(keys.items.isEmpty)
    }

    /// Another phone on the same Apple Account put its own identity there.
    /// This phone never overwrites it unasked, never deletes it, and never
    /// signs with it; asked, it replaces it.
    @Test func anotherPhonesIdentityIsNeverOverwrittenUnasked() async throws {
        let (first, firstKeys) = try await onboarded()
        try await first.setICloudKeychainIdentity(true)
        let theirs = try #require(firstKeys.items[KeyName.identity])
        let (second, secondKeys) = try await onboarded("Henry Flower")
        secondKeys.items[KeyName.identity] = theirs

        await #expect(throws: AppModel.SyncedIdentityConflict(name: "Leopold Bloom")) {
            try await second.setICloudKeychainIdentity(true)
        }
        #expect(!second.settings.iCloudKeychainIdentity)
        #expect(secondKeys.items[KeyName.identity]?.data == theirs.data)
        try await second.setICloudKeychainIdentity(false)
        #expect(secondKeys.items[KeyName.identity]?.data == theirs.data)
        _ = try second.addPersona(label: "Work", alias: false)
        #expect(secondKeys.items[KeyName.identity]?.data == theirs.data)

        try await second.setICloudKeychainIdentity(true, replacingOther: true)
        let replaced = try #require(secondKeys.items[KeyName.identity])
        #expect(try ExportBundle.decode(Array(replaced.data)).seed == (try second.identity().seed))

        // The first phone sees the change and stands back; its own seed, the
        // one it signs with, is untouched.
        firstKeys.items[KeyName.identity] = replaced
        await first.activate()
        #expect(!first.ownsSyncedIdentity)
        #expect(first.syncedIdentityConflict?.name == "Henry Flower")
        _ = try first.addPersona(label: "Work", alias: false)
        #expect(firstKeys.items[KeyName.identity]?.data == replaced.data)
        await first.eraseEverything()
        #expect(firstKeys.items[KeyName.identity]?.data == replaced.data)
    }

    /// Onboarding that declines "Continue as" leaves the synced identity
    /// alone unless the new one is to be kept there instead.
    @Test func startingAfreshReplacesTheSyncedIdentityOnlyWhenAsked() async throws {
        let (first, firstKeys) = try await onboarded()
        try await first.setICloudKeychainIdentity(true)
        let theirs = try #require(firstKeys.items[KeyName.identity])

        let keep = try await launched(keys: firstKeys.newPhone(after: [.iCloudKeychain]))
        #expect(keep.syncedIdentity != nil)
        try keep.finishOnboarding(profile: profile("Henry Flower"), appLock: false)
        #expect((keep.keys as? MemoryKeyStore)?.items[KeyName.identity]?.data == theirs.data)
        await keep.eraseEverything()
        #expect((keep.keys as? MemoryKeyStore)?.items[KeyName.identity]?.data == theirs.data)

        let replace = try await launched(keys: firstKeys.newPhone(after: [.iCloudKeychain]))
        try replace.finishOnboarding(profile: profile("Henry Flower"), appLock: false, iCloudKeychain: true)
        let replaced = try #require((replace.keys as? MemoryKeyStore)?.items[KeyName.identity])
        #expect(try ExportBundle.decode(Array(replaced.data)).seed == (try replace.identity().seed))
    }

    // MARK: - Asking

    /// An owner from before 1.1 is asked once, after updating; dismissing
    /// the sheet is remembered in the owner blob.
    @Test func existingOwnersAreAskedOnce() async throws {
        let (model, keys) = try await onboarded()
        #expect(!model.changingPhonesPrompt)
        model.settings.askedAboutChangingPhones = false
        try model.saveOwnerRecord()

        let updated = try await launched(keys: keys, store: model.store)
        #expect(updated.changingPhonesPrompt)
        #expect(!updated.settings.includeInBackup)
        #expect(!updated.settings.iCloudKeychainIdentity)
        updated.dismissChangingPhonesPrompt()
        #expect(!updated.changingPhonesPrompt)

        let later = try await launched(keys: keys, store: model.store)
        #expect(!later.changingPhonesPrompt)
        #expect(later.settings.askedAboutChangingPhones)
    }

    /// Settings shows when the last export was made.
    @Test func anExportRecordsWhenItWasMade() async throws {
        let (model, keys) = try await onboarded()
        #expect(model.settings.lastExport == nil)
        let before = AppModel.wholeSecondsNow()
        _ = try await model.exportData(passphrase: passphrase)
        let made = try #require(model.settings.lastExport)
        #expect(made >= before)
        let later = try await launched(keys: keys, store: model.store)
        #expect(later.settings.lastExport == made)
    }
}
