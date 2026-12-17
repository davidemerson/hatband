import Foundation
import LocalAuthentication
import Security

nonisolated extension KeyAccess {
    /// Follows `thisDeviceOnly` in both the access-control and plain branches.
    var accessible: CFString {
        thisDeviceOnly ? kSecAttrAccessibleWhenUnlockedThisDeviceOnly : kSecAttrAccessibleWhenUnlocked
    }

    var flags: SecAccessControlCreateFlags? {
        userPresence ? .userPresence : nil
    }
}

/// An `LAContext` in a box, so a read can hand it to the Security call off
/// the main actor and the write that follows can reuse it. `LAContext` is
/// usable from any thread; the box never reaches a third place.
nonisolated private final class AuthContext: @unchecked Sendable {
    let context: LAContext

    /// `silent` never shows UI: a call that would need a prompt fails with
    /// `errSecInteractionNotAllowed` instead.
    init(prompt: String?, silent: Bool = false) {
        context = LAContext()
        if let prompt {
            context.localizedReason = prompt
        }
        context.interactionNotAllowed = silent
    }
}

/// Generic passwords in the data-protection keychain, one per `KeyName`.
/// A read runs off the main actor: behind user presence it returns once
/// Face ID or the passcode has answered. A write never prompts.
@MainActor final class KeychainStore: KeyStore {
    nonisolated static let service = "link.hatband.ios"

    /// The context that satisfied the last prompting read, kept for the
    /// write that follows and consumed by it: rewriting the database key
    /// under new access asks once, at the read.
    private var authenticated: AuthContext?

    init() {}

    func read(_ name: String, prompt: String?) async throws -> Data? {
        let auth = AuthContext(prompt: prompt)
        let data = try await KeychainStore.copyMatching(name: name, auth: auth)
        if prompt != nil {
            authenticated = auth
        }
        return data
    }

    /// Updates the item in place, so a failure leaves the old one, and adds
    /// it when absent. An update the Keychain refuses, or one that leaves
    /// other protection than asked for (an access control it will not
    /// drop), ends in a replacement: delete, then an add whose attributes
    /// were built before anything was touched. So does a change of
    /// `synchronizable`, which is part of what names an item rather than an
    /// attribute an update can move: the item is either in iCloud Keychain
    /// or it is not.
    func write(_ name: String, _ data: Data, access: KeyAccess) throws {
        let protection = try KeychainStore.protectionAttributes(access)
        let adding = KeychainStore.addAttributes(name: name, data: data, protection: protection,
                                                 synchronizable: access.synchronizable)
        let existing = KeychainStore.storedAttributes(name: name)
        if existing.map({ KeychainStore.isSynchronizable($0) == access.synchronizable }) ?? true {
            var changes = protection
            changes[kSecValueData as String] = data
            let auth = authenticated ?? AuthContext(prompt: nil, silent: true)
            authenticated = nil
            // On the main thread a context that has not authenticated must
            // fail rather than prompt; the item is then replaced instead.
            auth.context.interactionNotAllowed = true
            var query = KeychainStore.baseAttributes(name: name)
            query[kSecUseAuthenticationContext as String] = auth.context
            switch SecItemUpdate(query as CFDictionary, changes as CFDictionary) {
            case errSecSuccess:
                if let stored = KeychainStore.storedAttributes(name: name), KeychainStore.protectionMatches(stored, access) {
                    return
                }
            case errSecItemNotFound:
                try KeychainStore.add(adding)
                return
            default:
                break
            }
        } else {
            authenticated = nil
        }
        // A replacement is the one path that is briefly empty. Take down what
        // protects the item first, so a refused add can put it back as it was
        // rather than leaving the phone with no key and every scanned person
        // unreadable.
        let previous = KeychainStore.storedAttributes(name: name)
        try delete(name)
        do {
            try KeychainStore.add(adding)
        } catch {
            if let previous, let restore = KeychainStore.restoreAttributes(name: name, data: data, from: previous) {
                try? KeychainStore.add(restore)
            } else {
                try? KeychainStore.add(adding)
            }
            throw error
        }
    }

    func delete(_ name: String) throws {
        let status = SecItemDelete(KeychainStore.baseAttributes(name: name) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeyStoreError.failed(status) }
    }

    // MARK: - Attributes

    /// Class, service and account, and `kSecAttrSynchronizableAny`: what
    /// names the item in every read, update and delete, so it is found
    /// whether it was written to this phone alone or to iCloud Keychain.
    nonisolated static func baseAttributes(name: String) -> [String: Any] {
        var attributes = itemAttributes(name: name)
        attributes[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        return attributes
    }

    /// Class, service and account. An add says which of the two the item
    /// is instead of matching either.
    nonisolated private static func itemAttributes(name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: name,
         kSecUseDataProtectionKeychain as String: true]
    }

    /// Whether stored attributes describe an item in iCloud Keychain. Absent
    /// reads as no: every item before 1.1 was written with `false`.
    nonisolated static func isSynchronizable(_ attributes: [String: Any]) -> Bool {
        attributes[kSecAttrSynchronizable as String] as? Bool ?? false
    }

    /// `kSecAttrAccessControl` with user presence, `kSecAttrAccessible`
    /// without; the accessibility constant follows `thisDeviceOnly` in both.
    nonisolated static func protectionAttributes(_ access: KeyAccess) throws -> [String: Any] {
        if let flags = access.flags {
            var error: Unmanaged<CFError>?
            guard let control = SecAccessControlCreateWithFlags(nil, access.accessible, flags, &error) else {
                throw KeyStoreError.failed(errSecParam)
            }
            return [kSecAttrAccessControl as String: control]
        }
        return [kSecAttrAccessible as String: access.accessible]
    }

    /// Everything `SecItemAdd` needs.
    nonisolated static func addAttributes(name: String, data: Data, protection: [String: Any],
                                          synchronizable: Bool) -> [String: Any] {
        var attributes = itemAttributes(name: name)
        attributes[kSecAttrSynchronizable as String] = synchronizable
        attributes.merge(protection) { _, new in new }
        attributes[kSecValueData as String] = data
        return attributes
    }

    /// An add that puts an item back under the protection it already had.
    /// The Keychain hands an access control back as an object, so it can go
    /// straight into the replacement. Nil when the attributes carry neither,
    /// which is when there is nothing to restore to.
    nonisolated static func restoreAttributes(name: String, data: Data, from stored: [String: Any]) -> [String: Any]? {
        var protection: [String: Any] = [:]
        if let control = stored[kSecAttrAccessControl as String] {
            protection[kSecAttrAccessControl as String] = control
        } else if let accessible = stored[kSecAttrAccessible as String] {
            protection[kSecAttrAccessible as String] = accessible
        } else {
            return nil
        }
        return addAttributes(name: name, data: data, protection: protection, synchronizable: isSynchronizable(stored))
    }

    /// Whether stored attributes carry exactly the protection `access` asks
    /// for: in iCloud Keychain or not as asked, its accessibility constant,
    /// and constraints only where user presence was asked for.
    ///
    /// The presence of an access control is not the test. iOS 26 hands one
    /// back for every item, constrained or not — a plain seed reads as
    /// `<SecAccessControlRef: aku>` — so taking any control to mean user
    /// presence made this return false for items that were already right, and
    /// sent every write down the replace path, which is the one path that
    /// leaves the item briefly absent.
    nonisolated static func protectionMatches(_ attributes: [String: Any], _ access: KeyAccess) -> Bool {
        guard isSynchronizable(attributes) == access.synchronizable else { return false }
        guard attributes[kSecAttrAccessible as String] as? String == access.accessible as String else {
            return false
        }
        guard let stored = attributes[kSecAttrAccessControl as String] else {
            // Nothing to constrain the item, which is right only where
            // nothing was meant to.
            return !access.userPresence
        }
        guard let flags = access.flags else { return !isConstrained(stored) }
        var error: Unmanaged<CFError>?
        guard let wanted = SecAccessControlCreateWithFlags(nil, access.accessible, flags, &error) else {
            return false
        }
        return CFEqual(wanted, stored as CFTypeRef)
    }

    /// Whether an access control carries any constraint beyond its protection
    /// class. The constraints are not readable through public API, so this
    /// reads the description, which lists the class and then each constraint
    /// after a semicolon: `aku` alone against
    /// `aku;od(cpo(DeviceOwnerAuthentication));odel(true);oe(true)`.
    /// `accessControlDescribesItsConstraints` pins that shape against the
    /// real Keychain so a change in it fails loudly here rather than quietly
    /// accepting a weaker item.
    nonisolated static func isConstrained(_ control: Any) -> Bool {
        (CFCopyDescription(control as CFTypeRef) as String).contains(";")
    }

    /// The item's attributes without its data, read silently: nil when
    /// absent, or when the Keychain would have to prompt for them.
    nonisolated static func storedAttributes(name: String) -> [String: Any]? {
        var query = baseAttributes(name: name)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecUseAuthenticationContext as String] = AuthContext(prompt: nil, silent: true).context
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? [String: Any]
    }

    // MARK: - Security calls

    /// The read, off the main actor: with user presence on the item it
    /// returns once the prompt has been answered.
    @concurrent nonisolated private static func copyMatching(name: String, auth: AuthContext) async throws -> Data? {
        var query = baseAttributes(name: name)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecUseAuthenticationContext as String] = auth.context
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            return result as? Data
        case errSecItemNotFound:
            return nil
        case errSecUserCanceled, errSecAuthFailed:
            throw KeyStoreError.cancelled
        case errSecInteractionNotAllowed:
            throw KeyStoreError.notAvailable
        default:
            throw KeyStoreError.failed(status)
        }
    }

    nonisolated private static func add(_ attributes: [String: Any]) throws {
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeyStoreError.failed(status) }
    }
}
