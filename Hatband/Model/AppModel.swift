import CryptoKit
import Foundation
import HatbandCore
import LocalAuthentication
import SwiftUI
import UIKit

/// The one model. State, lifecycle and lock live here; cards, sharing,
/// people and backup are extensions in their own files.
@MainActor @Observable final class AppModel {
    nonisolated enum Phase: Equatable {
        case loading, protectedDataUnavailable, storeUnavailable, onboarding, ready
        /// The owner is here and the seed that signs its card is not: a backup
        /// restored from a phone that kept the seed to itself. `RecoveryView`
        /// offers an export, or a new identity that keeps the people.
        case recovery
    }

    nonisolated struct Sharing: Equatable {
        var personaID: [UInt8]
        var endsAt: Date
    }

    var phase: Phase = .loading
    var profile = Profile()
    var personas: [Persona] = []
    var settings = Settings()
    var selectedPersonaID: [UInt8]?
    /// People, Where and Settings show `LockedView` while true.
    var locked = true
    /// Empty while locked.
    var people: [Person] = []
    var sharing: Sharing?
    /// Drives `ReviewSheet` via `.sheet(item:)`.
    var pendingReview: Review?
    /// Scans saved since launch, which is all `RatingPrompt` needs to decide
    /// when to ask. Deliberately not persisted: the boundary lint leaves nowhere
    /// to put it but the store, and that would be a schema version for the one
    /// 1.0.0 wrote.
    private(set) var savedScansThisLaunch = 0
    /// Drives the import passphrase sheet.
    var pendingImport: Data?
    var route = Route()
    /// The forget buffer, kept for `undoWindow`; emptied by `lock()`.
    var undo: Person?
    /// Advances on every `forget` and `restoreForgotten`, so an expiry timer
    /// started for an earlier forget never clears a later one.
    var undoGeneration = 0
    /// A card, export or route that arrived before `phase` allowed it,
    /// performed once by `performDeferredOpen()`.
    var deferredOpen: DeferredOpen?
    var error: AppError?
    /// `PrivacyCover`: scene inactive or screen captured. Both halves are real
    /// now — the comment described the second one for a version before anything
    /// implemented it.
    var covered = false
    /// Whether the screen is being recorded or mirrored, observed rather than
    /// polled. `CardView` hides the code on this.
    private(set) var captured = false
    private var sceneActive = true
    private var captureWatch: Task<Void, Never>?
    /// Nil while locked.
    var dbKey: SymmetricKey?
    /// The signing identity: read from the Keychain by `load()`, set by
    /// onboarding and restore, dropped by an erase. Held so a card is built
    /// without a Keychain call; the seed item never prompts.
    var signingIdentity: Identity?
    /// The persona-index counter as stored, nil until a persona has been
    /// added after onboarding: read by `load()`, written through by
    /// `storePersonaIndex`. `personaIndexKnown` stays false until a read
    /// has succeeded, so an index is never allotted on a guess.
    var personaIndexCounter: UInt32?
    var personaIndexKnown = false
    /// The last seed read succeeded and found nothing. Distinct from a read
    /// that failed, which `activate()` retries: this one is `.recovery` when
    /// an owner is here.
    var seedAbsent = false
    /// What iCloud Keychain holds, found while onboarding: offered as
    /// "Continue as".
    var syncedIdentity: SyncedIdentity?
    /// Whether the `identity` item in iCloud Keychain is this phone's to keep
    /// current and to delete. False until a read has shown it absent or
    /// holding this seed: another phone on the same Apple Account may have
    /// put its own identity there, and that one is never overwritten
    /// unasked, nor deleted.
    var ownsSyncedIdentity = false
    /// The name on the other identity iCloud Keychain holds, while the
    /// setting is on and this phone cannot keep its own there.
    var syncedIdentityConflict: SyncedIdentityConflict?
    /// The one-time "Keep Hatband when you change phones" sheet: for an
    /// owner whose blob predates the question.
    var changingPhonesPrompt = false
    /// The database key read succeeded and found nothing: the people stored
    /// here can never be opened. Settings then offers to remove them.
    var databaseKeyMissing = false
    /// Records that would not open at the last unlock, by persona id. They
    /// stay stored; everyone else is shown.
    var unreadablePeople: [Data] = []
    /// Advances on every `lock()`, so an unlock whose prompt was answered
    /// after the app went to the background does not undo the lock.
    var lockGeneration = 0
    /// Nil means the App Group container.
    var widgetDirectory: URL?
    var undoWindow: Duration = .seconds(10)
    /// The "Saved" notice after a scanned card is kept, with a way to the
    /// person; it goes after `savedWindow`, or at the next save.
    var saved: SavedNotice?
    var savedWindow: Duration = .seconds(4)
    /// Read when a timed notice starts: VoiceOver gets each one for longer,
    /// since reaching its button by swiping takes longer than a tap.
    @ObservationIgnored var voiceOverRunning: () -> Bool = { UIAccessibility.isVoiceOverRunning }
    /// Test hook, nil in production: fires on every `updateSharingActivity()`.
    @ObservationIgnored var onSharingActivityUpdate: (() -> Void)?

    let keys: any KeyStore
    private(set) var store: Store?
    var protectedDataAvailable: () -> Bool
    private let makeStore: () throws -> Store
    /// The activation in flight, shared by a second `.active` that lands
    /// before it settles, so `load()` cannot run twice.
    @ObservationIgnored private var activation: Task<Void, Never>?
    /// The unlock in flight, shared by every caller until it settles, so a
    /// second tap while the prompt is up does not ask again.
    @ObservationIgnored private var unlocking: Task<Bool, Never>?

    init(keys: any KeyStore, makeStore: @escaping () throws -> Store) {
        self.keys = keys
        self.makeStore = makeStore
        self.protectedDataAvailable = { UIApplication.shared.isProtectedDataAvailable }
    }

    static func live() -> AppModel {
        AppModel(keys: KeychainStore(), makeStore: { try Store.onDisk() })
    }

    /// A memory key store, an in-memory store, a temp widget directory
    /// and a short undo window.
    static func inMemory() throws -> AppModel {
        let model = AppModel(keys: MemoryKeyStore(), makeStore: { try Store.inMemory() })
        model.protectedDataAvailable = { true }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Widget-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        model.widgetDirectory = directory
        model.undoWindow = .milliseconds(50)
        model.savedWindow = .milliseconds(50)
        model.voiceOverRunning = { false }
        return model
    }

    /// Eight random bytes for a new persona.
    static func randomPersonaID() -> [UInt8] {
        var bytes: [UInt8] = []
        for _ in 0..<8 {
            bytes.append(UInt8.random(in: 0...255))
        }
        return bytes
    }

    /// Four big-endian bytes, as `storePersonaIndex` writes them; nil for
    /// anything else.
    nonisolated static func personaIndex(from data: Data?) -> UInt32? {
        guard let data, data.count == 4 else { return nil }
        let bytes = Array(data)
        return UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3])
    }

    // MARK: - Lifecycle

    /// Counts a scan that reached the store, and asks for a rating on the nth.
    /// The rule lives here rather than at the call site so there is one of it.
    func countSavedScan() {
        savedScansThisLaunch += 1
        if RatingPrompt.shouldAsk(saves: savedScansThisLaunch) {
            RatingPrompt.ask()
        }
    }

    /// Starts the capture watch, once. Idempotent: `load()` can run again.
    func watchScreenCapture() {
        guard captureWatch == nil else { return }
        captureWatch = Task { [weak self] in
            for await captured in Screen.captureChanges() {
                guard let self else { return }
                self.captured = captured
                self.refreshCover()
            }
        }
    }

    private func refreshCover() {
        covered = !sceneActive || captured
    }

    func scenePhase(_ phase: ScenePhase) {
        switch phase {
        case .active:
            sceneActive = true
            refreshCover()
            // Nothing writes share files any more; this clears what builds
            // that did left behind.
            TransferredFiles.sweep()
            Task { await self.activate() }
        case .inactive:
            sceneActive = false
            refreshCover()
            // The last phase in which iOS still takes a brightness write.
            Screen.restoreBrightness()
        case .background:
            lock()
            Screen.restoreBrightness()
        @unknown default:
            break
        }
    }

    /// Loads on the first activation; afterwards re-asserts protection,
    /// reads what a failed Keychain read left behind, and reconciles
    /// activities. Calls that overlap share one run.
    func activate() async {
        if let activation {
            return await activation.value
        }
        let task = Task { await self.performActivation() }
        activation = task
        await task.value
        activation = nil
    }

    private func performActivation() async {
        if store == nil {
            await load()
            return
        }
        store?.reassertProtection()
        let hadIdentity = signingIdentity != nil
        if (phase == .ready && signingIdentity == nil) || !personaIndexKnown {
            await loadKeychainState()
        }
        switch phase {
        case .ready where seedAbsent:
            // The read that failed at load has now found nothing at all.
            if await !recoverIdentityFromICloudKeychain() {
                phase = .recovery
            }
        case .ready:
            if !hadIdentity, signingIdentity != nil {
                // The card, the widget and the share feed were drawn without
                // a seed; now there is one.
                refreshFeeds()
            }
            await refreshSyncedIdentity()
        case .recovery:
            // iCloud Keychain can arrive minutes after a new phone is set up.
            await checkRecoveryAgain()
        case .onboarding where syncedIdentity == nil:
            await lookForSyncedIdentity()
        default:
            break
        }
        await reconcileActivities()
        // The share feed's cards are signed for a day, and the signature
        // covers it, so the Messages extension cannot correct one that has
        // passed. `load()` only runs on the first activation, so this is the
        // only place a plain foreground can notice midnight went by.
        refreshShareFeedIfStale()
    }

    /// Opens the store once protected data is available, waiting for the
    /// notification otherwise, reads the Keychain items that never prompt,
    /// and reads the owner blob.
    func load() async {
        guard protectedDataAvailable() else {
            phase = .protectedDataUnavailable
            await ProtectedDataWaiter().wait()
            return await load()
        }
        watchScreenCapture()
        // Three unrelated things used to share one `do`, so any of them landed
        // on "Hatband cannot open its storage" — including a blob written by a
        // newer version, which has its own sentence and its own way out, and a
        // failed backup-exclusion, which is not a reason to refuse to run.
        let store: Store
        do {
            store = try openStore()
            // Before `.ready`, so the Card tab never draws without them.
            await loadKeychainState()
        } catch {
            phase = .storeUnavailable
            self.error = AppError(error)
            Log.failure("load", error)
            return
        }
        let owner: (profile: Profile, personas: [Persona], settings: Settings)?
        do {
            owner = try store.owner().map { try OwnerCodec.decode(Array($0.blob)) }
        } catch {
            // The store opened; what it holds cannot be read. `AppError` already
            // says whether that is a newer version or damage, and the screen
            // offers the only two things that can help.
            phase = .storeUnavailable
            self.error = AppError(error)
            Log.failure("load", error)
            return
        }
        if let owner {
            profile = owner.profile
            personas = owner.personas
            settings = owner.settings
            selectedPersonaID = personas.first { $0.id == settings.lastPersonaID }?.id ?? personas.first?.id
        }
        // Not fatal: a read-only volume or a full disk is no reason to send a
        // loaded app back to the error screen, and this used to run after
        // `phase = .ready` and undo it.
        do {
            try store.setExcludedFromBackup(!settings.includeInBackup)
        } catch {
            Log.failure("excludeFromBackup", error)
        }
        if owner == nil {
            await lookForSyncedIdentity()
            phase = .onboarding
        } else if seedAbsent, await !recoverIdentityFromICloudKeychain() {
            // Before 1.1 this came up `.ready` with no identity: no card, no
            // export, restore refused, and Erase the only way out.
            phase = .recovery
        } else {
            await enterReady()
        }
        await reconcileActivities()
        refreshFeeds()
        performDeferredOpen()
    }

    /// `.ready`, and what follows it on every path there: the iCloud Keychain
    /// copy checked, the one-time question queued, and an unlock when app lock
    /// is off.
    func enterReady() async {
        phase = .ready
        await refreshSyncedIdentity()
        changingPhonesPrompt = !settings.askedAboutChangingPhones
        if !settings.appLock {
            _ = await unlock()
        }
    }

    /// Reads the seed and the persona-index counter into memory. A failed
    /// read is logged, not fatal: `identity()` and `storedPersonaIndex()`
    /// throw until `activate()` reads again.
    func loadKeychainState() async {
        do {
            let data = try await keys.read(KeyName.seed, prompt: nil)
            signingIdentity = try data.map { try Identity(seed: Array($0)) }
            seedAbsent = data == nil
        } catch {
            Log.failure("read seed", error)
        }
        do {
            let data = try await keys.read(KeyName.personaIndex, prompt: nil)
            personaIndexCounter = AppModel.personaIndex(from: data)
            personaIndexKnown = true
        } catch {
            Log.failure("read persona index", error)
        }
    }

    /// Reads the database key, prompting when app lock is on, and decrypts
    /// every person. False, with `error` set, when that fails. Calls that
    /// overlap share one prompt and one answer.
    func unlock() async -> Bool {
        if let unlocking {
            return await unlocking.value
        }
        let task = Task { await self.performUnlock() }
        unlocking = task
        let unlocked = await task.value
        if unlocking == task {
            unlocking = nil
        }
        return unlocked
    }

    /// A record that will not open is skipped and named in
    /// `unreadablePeople`, not allowed to hide everyone else. A `lock()` that
    /// lands while the prompt is up wins: nothing decrypted outlives it.
    private func performUnlock() async -> Bool {
        let generation = lockGeneration
        do {
            guard let data = try await keys.read(KeyName.database, prompt: String(localized: "Unlock the people you have scanned.")) else {
                guard generation == lockGeneration else { return false }
                databaseKeyMissing = true
                throw AppError.storage(String(localized: "The key that opens the people you have scanned is not on this iPhone. Restore them from an export, or remove them in Settings."))
            }
            let key = SymmetricKey(data: data)
            var loaded: [Person] = []
            var unreadable: [Data] = []
            if let store {
                for record in try store.people() {
                    do {
                        let aad = Sealer.aad(domain: Sealer.personDomain, id: record.personaID)
                        let bytes = try Sealer.open(record.sealed, key: key, aad: aad)
                        loaded.append(try PersonCodec.decode(bytes))
                    } catch {
                        Log.failure("open person", error)
                        unreadable.append(record.personaID)
                    }
                }
            }
            guard generation == lockGeneration else { return false }
            databaseKeyMissing = false
            dbKey = key
            // Oldest first, so `people(matching:)` can break timestamp ties by position.
            people = loaded.sorted { ($0.updatedAt, $0.createdAt) < ($1.updatedAt, $1.createdAt) }
            unreadablePeople = unreadable
            locked = false
            if !unreadable.isEmpty {
                error = .storage(String(localized: "\(unreadable.count) of the people you have scanned could not be opened. They stay stored; everyone else is here."))
            }
            return true
        } catch {
            guard generation == lockGeneration else { return false }
            self.error = AppError(error)
            return false
        }
    }

    /// No-op when app lock is off. The forget buffer goes with the people:
    /// a decrypted person does not outlive the lock.
    func lock() {
        guard settings.appLock else { return }
        dbKey = nil
        people = []
        saved = nil
        undo = nil
        undoGeneration += 1
        lockGeneration += 1
        unlocking = nil
        locked = true
    }

    func canUseAppLock() -> Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    /// Generates the identity and database key, writes both, creates the
    /// first persona and saves the owner. Leaves the model unlocked. The two
    /// "When you change phones" answers decide where the seed and the key
    /// may go; onboarding asked, so the one-time sheet never follows.
    func finishOnboarding(profile: Profile, appLock: Bool, includeInBackup: Bool = false,
                          iCloudKeychain: Bool = false) throws {
        let identity = Identity.generate()
        try keys.write(KeyName.seed, Data(identity.seed), access: .seed(includeInBackup: includeInBackup))
        let key = SymmetricKey(size: .bits256)
        let keyData = key.withUnsafeBytes { Data($0) }
        try keys.write(KeyName.database, keyData, access: .database(appLock: appLock, includeInBackup: includeInBackup))
        signingIdentity = identity
        seedAbsent = false
        let persona = Persona(id: AppModel.randomPersonaID(), label: String(localized: "Personal", comment: "The first persona's label"), keyIndex: 0, color: 1,
                              channels: profile.presentChannels)
        var settings = Settings()
        settings.appLock = appLock
        settings.includeInBackup = includeInBackup
        settings.iCloudKeychainIdentity = iCloudKeychain
        settings.askedAboutChangingPhones = true
        settings.lastPersonaID = persona.id
        self.profile = profile
        self.personas = [persona]
        self.settings = settings
        self.selectedPersonaID = persona.id
        // Onboarding showed any identity iCloud Keychain held and offered to
        // continue as it; starting afresh with the option on replaces it.
        ownsSyncedIdentity = iCloudKeychain
        syncedIdentity = nil
        try saveOwner()
        do {
            try store?.setExcludedFromBackup(!includeInBackup)
        } catch {
            Log.failure("excludeFromBackup", error)
        }
        dbKey = key
        people = []
        locked = false
        phase = .ready
        // The Messages extension offers what the share feed holds; without
        // this it offered nothing until the first change to the card.
        refreshFeeds()
        performDeferredOpen()
    }

    /// Encodes the owner blob into the single `OwnerRecord` and saves; with
    /// the iCloud Keychain option on, the synced copy follows. That copy
    /// failing is logged rather than thrown — the owner is saved, and
    /// `activate()` writes the copy again — so a toggle that must know uses
    /// `writeSyncedIdentity()` itself.
    func saveOwner() throws {
        try saveOwnerRecord()
        guard settings.iCloudKeychainIdentity, ownsSyncedIdentity else { return }
        do {
            try writeSyncedIdentity()
        } catch {
            Log.failure("write identity", error)
        }
    }

    /// The owner blob into the store, and nothing else.
    func saveOwnerRecord() throws {
        let store = try openStore()
        let blob = Data(OwnerCodec.encode(profile: profile, personas: personas, settings: settings))
        if let record = try store.owner() {
            record.blob = blob
        } else {
            store.insert(OwnerRecord(blob: blob))
        }
        try store.save()
        store.reassertProtection()
    }

    /// The identity `load()` read, or onboarding or a restore set. Throws
    /// until then.
    func identity() throws -> Identity {
        guard let signingIdentity else { throw AppError.storage(String(localized: "No identity")) }
        return signingIdentity
    }

    /// The database key, unlocking first when needed. `.cancelled` when
    /// the user declines.
    func requireKey() async throws -> SymmetricKey {
        if let dbKey {
            return dbKey
        }
        guard await unlock(), let dbKey else { throw AppError.cancelled }
        return dbKey
    }

    /// After `store.erase()`: drops the store, removes its directory and
    /// resets every piece of state. The Keychain items are gone, so the
    /// counter is known to be absent.
    func resetAfterErase() {
        let directory = store?.directory
        store = nil
        if let directory {
            Store.removeDirectory(at: directory)
        }
        profile = Profile()
        personas = []
        settings = Settings()
        selectedPersonaID = nil
        locked = true
        people = []
        sharing = nil
        pendingReview = nil
        pendingImport = nil
        route = Route()
        undo = nil
        undoGeneration += 1
        deferredOpen = nil
        error = nil
        covered = false
        dbKey = nil
        signingIdentity = nil
        personaIndexCounter = nil
        personaIndexKnown = true
        seedAbsent = true
        syncedIdentity = nil
        ownsSyncedIdentity = false
        syncedIdentityConflict = nil
        changingPhonesPrompt = false
        databaseKeyMissing = false
        unreadablePeople = []
        lockGeneration += 1
        unlocking = nil
        phase = .onboarding
    }

    // MARK: - Private

    /// The open store, opening it on first use (after `load()` or after an
    /// erase, when onboarding runs again).
    private func openStore() throws -> Store {
        if let store {
            return store
        }
        let store = try makeStore()
        self.store = store
        store.reassertProtection()
        // A directory created here (onboarding again after an erase) must
        // start outside backups now, not at the next launch.
        try store.setExcludedFromBackup(!settings.includeInBackup)
        return store
    }
}

/// Suspends until `protectedDataDidBecomeAvailableNotification` is posted.
@MainActor private final class ProtectedDataWaiter: NSObject {
    private var continuation: CheckedContinuation<Void, Never>?

    func wait() async {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            NotificationCenter.default.addObserver(
                self, selector: #selector(didBecomeAvailable),
                name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        }
    }

    @objc private func didBecomeAvailable() {
        NotificationCenter.default.removeObserver(self)
        continuation?.resume()
        continuation = nil
    }
}
