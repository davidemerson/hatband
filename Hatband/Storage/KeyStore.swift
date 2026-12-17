import Foundation

/// Where the secrets live. `KeychainStore` in the app, `MemoryKeyStore` in tests.
@MainActor protocol KeyStore: AnyObject {
    /// Nil when absent. `prompt` is shown when the item needs user presence;
    /// the call suspends until the prompt is answered and never blocks the
    /// main thread.
    func read(_ name: String, prompt: String?) async throws -> Data?
    /// Creates the item, or rewrites it under `access`. An update happens in
    /// place. A replacement — which is what dropping an access control needs,
    /// since the Keychain will not update one away — deletes and adds, and
    /// puts the old item back if the add is refused.
    func write(_ name: String, _ data: Data, access: KeyAccess) throws
    func delete(_ name: String) throws
}

nonisolated enum KeyStoreError: Error, Equatable {
    case cancelled
    case notAvailable
    case failed(OSStatus)
}

nonisolated enum KeyName {
    static let seed = "seed"
    static let database = "dbkey"
    /// Next persona key index; indices are never reused.
    static let personaIndex = "persona-index"
    /// The identity kept in iCloud Keychain, when the user turns that on:
    /// an `ExportBundle` with no people — seed, owner blob and counter — the
    /// one synchronizable item. See `AppModel+Identity.swift`.
    static let identity = "identity"
}
