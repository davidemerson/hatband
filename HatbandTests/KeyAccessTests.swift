import Security
import Testing
@testable import Hatband

struct KeyAccessTests {
    @Test func fourCombinations() {
        let deviceOnlyPresence = KeyAccess(thisDeviceOnly: true, userPresence: true)
        #expect(deviceOnlyPresence.accessible as String == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        #expect(deviceOnlyPresence.flags == SecAccessControlCreateFlags.userPresence)

        let deviceOnlyPlain = KeyAccess(thisDeviceOnly: true, userPresence: false)
        #expect(deviceOnlyPlain.accessible as String == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        #expect(deviceOnlyPlain.flags == nil)

        let migratingPresence = KeyAccess(thisDeviceOnly: false, userPresence: true)
        #expect(migratingPresence.accessible as String == kSecAttrAccessibleWhenUnlocked as String)
        #expect(migratingPresence.flags == SecAccessControlCreateFlags.userPresence)

        let migratingPlain = KeyAccess(thisDeviceOnly: false, userPresence: false)
        #expect(migratingPlain.accessible as String == kSecAttrAccessibleWhenUnlocked as String)
        #expect(migratingPlain.flags == nil)
    }

    @Test func databasePolicy() {
        #expect(KeyAccess.database(appLock: true, includeInBackup: false) == KeyAccess(thisDeviceOnly: true, userPresence: true))
        #expect(KeyAccess.database(appLock: false, includeInBackup: false) == KeyAccess(thisDeviceOnly: true, userPresence: false))
        #expect(KeyAccess.database(appLock: true, includeInBackup: true) == KeyAccess(thisDeviceOnly: false, userPresence: true))
        #expect(KeyAccess.database(appLock: false, includeInBackup: true) == KeyAccess(thisDeviceOnly: false, userPresence: false))
    }

    /// The seed and the counter follow "Include in backup" and never prompt.
    /// Before 1.1 the seed was ThisDeviceOnly whatever the setting said, and a
    /// restored backup arrived without the identity that signs the card.
    @Test func seedFollowsTheBackupChoice() {
        #expect(KeyAccess.seed(includeInBackup: false) == KeyAccess(thisDeviceOnly: true, userPresence: false))
        #expect(KeyAccess.seed(includeInBackup: true) == KeyAccess(thisDeviceOnly: false, userPresence: false))
        #expect(!KeyAccess.seed(includeInBackup: true).synchronizable)
    }

    /// A synchronizable item can be neither ThisDeviceOnly nor behind user
    /// presence: the Keychain refuses the first, and an access control never
    /// syncs. The public initialiser cannot ask for one, so the only
    /// synchronizable value is `iCloudKeychain`.
    @Test func synchronizableIsOnlyTheICloudKeychainValue() {
        let synced = KeyAccess.iCloudKeychain
        #expect(synced.synchronizable)
        #expect(!synced.thisDeviceOnly)
        #expect(!synced.userPresence)
        #expect(synced.accessible as String == kSecAttrAccessibleWhenUnlocked as String)
        #expect(synced.flags == nil)
        for deviceOnly in [false, true] {
            for presence in [false, true] {
                let access = KeyAccess(thisDeviceOnly: deviceOnly, userPresence: presence)
                #expect(!access.synchronizable)
                #expect(access != synced)
            }
        }
        for backup in [false, true] {
            #expect(!KeyAccess.database(appLock: true, includeInBackup: backup).synchronizable)
            #expect(!KeyAccess.database(appLock: false, includeInBackup: backup).synchronizable)
        }
    }
}
