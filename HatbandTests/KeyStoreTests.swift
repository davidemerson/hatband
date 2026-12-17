import Foundation
import Testing
@testable import Hatband

@MainActor struct KeyStoreTests {
    @Test func absentReadsNil() async throws {
        let store = MemoryKeyStore()
        #expect(try await store.read(KeyName.seed, prompt: nil) == nil)
    }

    @Test func writeReplaces() async throws {
        let store = MemoryKeyStore()
        try store.write(KeyName.database, Data([1]), access: .database(appLock: true, includeInBackup: false))
        try store.write(KeyName.database, Data([2]), access: .database(appLock: false, includeInBackup: true))
        #expect(try await store.read(KeyName.database, prompt: nil) == Data([2]))
        #expect(store.items[KeyName.database]?.access == .database(appLock: false, includeInBackup: true))
        #expect(store.items.count == 1)
    }

    @Test func deleteRemoves() async throws {
        let store = MemoryKeyStore()
        try store.write(KeyName.seed, Data([1]), access: .seed(includeInBackup: false))
        try store.delete(KeyName.seed)
        #expect(try await store.read(KeyName.seed, prompt: nil) == nil)
        try store.delete(KeyName.seed)
        #expect(store.items.isEmpty)
    }

    @Test func promptsRecorded() async throws {
        let store = MemoryKeyStore()
        try store.write(KeyName.database, Data([1]), access: .database(appLock: true, includeInBackup: false))
        _ = try await store.read(KeyName.database, prompt: "Unlock")
        _ = try await store.read(KeyName.database, prompt: nil)
        _ = try await store.read(KeyName.database, prompt: "Again")
        #expect(store.prompts == ["Unlock", "Again"])
    }

    @Test func failNextReadThrowsOnce() async throws {
        let store = MemoryKeyStore()
        try store.write(KeyName.seed, Data([7]), access: .seed(includeInBackup: false))
        store.failNextRead = .cancelled
        await #expect(throws: KeyStoreError.cancelled) {
            try await store.read(KeyName.seed, prompt: nil)
        }
        #expect(store.failNextRead == nil)
        #expect(try await store.read(KeyName.seed, prompt: nil) == Data([7]))
    }

    /// The contract every store keeps: a write that fails leaves the item
    /// as it was, data and access alike.
    @Test func failNextWriteLeavesTheItem() async throws {
        let store = MemoryKeyStore()
        try store.write(KeyName.database, Data([1]), access: .database(appLock: true, includeInBackup: false))
        store.failNextWrite = .failed(-25299)
        #expect(throws: KeyStoreError.failed(-25299)) {
            try store.write(KeyName.database, Data([2]), access: .database(appLock: false, includeInBackup: false))
        }
        #expect(store.failNextWrite == nil)
        #expect(try await store.read(KeyName.database, prompt: nil) == Data([1]))
        #expect(store.items[KeyName.database]?.access == .database(appLock: true, includeInBackup: false))
        try store.write(KeyName.database, Data([2]), access: .database(appLock: false, includeInBackup: false))
        #expect(store.items[KeyName.database]?.data == Data([2]))
        #expect(store.items[KeyName.database]?.access == .database(appLock: false, includeInBackup: false))
    }

    /// A read behind a prompt suspends; the double can stand in for one.
    @Test func readDelaySuspends() async throws {
        let store = MemoryKeyStore()
        try store.write(KeyName.seed, Data([1]), access: .seed(includeInBackup: false))
        store.readDelay = .milliseconds(50)
        let started = ContinuousClock.now
        #expect(try await store.read(KeyName.seed, prompt: nil) == Data([1]))
        #expect(ContinuousClock.now - started >= .milliseconds(40))
    }

    @Test func eventsFire() async throws {
        let store = MemoryKeyStore()
        var events: [String] = []
        store.onEvent = { events.append($0) }
        try store.write(KeyName.seed, Data([1]), access: .seed(includeInBackup: false))
        _ = try await store.read(KeyName.seed, prompt: nil)
        try store.delete(KeyName.seed)
        #expect(events == ["write seed", "read seed", "delete seed"])
    }

    /// What a new phone starts with: a backup brings what is not
    /// ThisDeviceOnly and not synced; iCloud Keychain brings what is synced.
    @Test func newPhoneKeepsWhatEachWayCarries() throws {
        let store = MemoryKeyStore()
        try store.write("local", Data([1]), access: .seed(includeInBackup: false))
        try store.write("backed", Data([2]), access: .seed(includeInBackup: true))
        try store.write("guarded", Data([3]), access: .database(appLock: true, includeInBackup: true))
        try store.write("synced", Data([4]), access: .iCloudKeychain)

        #expect(Set(store.newPhone(after: []).items.keys).isEmpty)
        #expect(Set(store.newPhone(after: [.backup]).items.keys) == ["backed", "guarded"])
        #expect(Set(store.newPhone(after: [.iCloudKeychain]).items.keys) == ["synced"])
        let both = store.newPhone(after: [.backup, .iCloudKeychain])
        #expect(Set(both.items.keys) == ["backed", "guarded", "synced"])
        #expect(both.items["synced"]?.access == .iCloudKeychain)
        #expect(both.items["backed"]?.data == Data([2]))
    }

    /// One item per name: moving it into iCloud Keychain replaces it.
    @Test func writeUnderOtherSynchronizableReplaces() throws {
        let store = MemoryKeyStore()
        try store.write(KeyName.identity, Data([1]), access: .seed(includeInBackup: true))
        try store.write(KeyName.identity, Data([2]), access: .iCloudKeychain)
        #expect(store.items.count == 1)
        #expect(store.items[KeyName.identity]?.access.synchronizable == true)
    }

    @Test func failDeletesKeepsThoseItems() throws {
        let store = MemoryKeyStore()
        try store.write(KeyName.seed, Data([1]), access: .seed(includeInBackup: false))
        try store.write(KeyName.database, Data([2]), access: .seed(includeInBackup: false))
        store.failDeletes[KeyName.database] = .failed(-25300)
        #expect(throws: KeyStoreError.failed(-25300)) {
            try store.delete(KeyName.database)
        }
        try store.delete(KeyName.seed)
        #expect(Set(store.items.keys) == [KeyName.database])
    }
}
