import Foundation

/// The test double: records every prompt and can fail one read, write or delete.
/// One item per name, as `KeychainStore` finds one whichever way it was
/// written; a write under other access replaces it, `synchronizable` included.
@MainActor final class MemoryKeyStore: KeyStore {
    /// How items reach a new phone. `newPhone(after:)` keeps what each brings.
    nonisolated enum Arrival: Hashable, Sendable {
        /// An encrypted computer backup, an iCloud backup or Quick Start:
        /// every item not marked ThisDeviceOnly and not in iCloud Keychain.
        case backup
        /// Signing in to the same Apple Account with iCloud Keychain on:
        /// the synchronizable items, and nothing else.
        case iCloudKeychain
    }

    var items: [String: (data: Data, access: KeyAccess)] = [:]
    /// Every prompt shown, for assertions.
    var prompts: [String] = []
    /// Thrown by the next `read`, then cleared.
    var failNextRead: KeyStoreError?
    /// Thrown by the next `write`, then cleared; the item is left as it was.
    var failNextWrite: KeyStoreError?
    /// Thrown by the next `delete`, then cleared; the item stays.
    var failNextDelete: KeyStoreError?
    /// Thrown by every `delete` of these names; the items stay.
    var failDeletes: [String: KeyStoreError] = [:]
    /// How long a read suspends, as one behind a prompt would. Nil returns at once.
    var readDelay: Duration?
    /// Test hook: "read <name>", "write <name>", "delete <name>".
    var onEvent: ((String) -> Void)?

    init() {}

    func read(_ name: String, prompt: String?) async throws -> Data? {
        onEvent?("read " + name)
        if let prompt { prompts.append(prompt) }
        if let readDelay {
            try? await Task.sleep(for: readDelay)
        }
        if let failure = failNextRead {
            failNextRead = nil
            throw failure
        }
        return items[name]?.data
    }

    func write(_ name: String, _ data: Data, access: KeyAccess) throws {
        onEvent?("write " + name)
        if let failure = failNextWrite {
            failNextWrite = nil
            throw failure
        }
        items[name] = (data: data, access: access)
    }

    func delete(_ name: String) throws {
        onEvent?("delete " + name)
        if let failure = failNextDelete {
            failNextDelete = nil
            throw failure
        }
        if let failure = failDeletes[name] {
            throw failure
        }
        items[name] = nil
    }

    /// The Keychain another iPhone starts with after `arrivals`: a store
    /// holding only the items that would have made the journey.
    func newPhone(after arrivals: Set<Arrival>) -> MemoryKeyStore {
        let phone = MemoryKeyStore()
        for (name, item) in items {
            let synced = item.access.synchronizable && arrivals.contains(.iCloudKeychain)
            let restored = !item.access.synchronizable && !item.access.thisDeviceOnly && arrivals.contains(.backup)
            if synced || restored {
                phone.items[name] = item
            }
        }
        return phone
    }
}
