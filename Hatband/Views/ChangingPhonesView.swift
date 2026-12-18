import Foundation
import SwiftUI

/// What each way of moving to a new phone carries, said once so Settings,
/// onboarding and the one-time sheet say the same thing.
nonisolated enum ChangingPhonesText {
    static let backup = String(localized: "Your card, your signing seed, the people you have scanned and the key that opens them go into iCloud and computer backups, and come back when one is restored to a new iPhone or moved with Quick Start. A computer backup has to be encrypted for the keys to come along. Apple can read an iCloud backup unless Advanced Data Protection is on for your account. Off, all of it exists on this iPhone alone.")
    static let iCloudKeychain = String(localized: "Your card, your personas and your signing seed are kept in iCloud Keychain, end-to-end encrypted, so a new iPhone signed in to your Apple Account can continue as you with the same keys. The people you have scanned never go there. This is the one thing Hatband sends off this iPhone without you tapping a button each time.")

    static func conflict(_ name: String?) -> String {
        if let name {
            return String(localized: "iCloud Keychain holds another Hatband identity, \(name), from another iPhone. This iPhone's identity is not kept there.")
        }
        return String(localized: "iCloud Keychain holds another Hatband identity, from another iPhone. This iPhone's identity is not kept there.")
    }
}

/// "Include in backup" and "Keep my identity in iCloud Keychain", each a
/// toggle that goes through the model and reports a refusal. Turning the
/// second on over another phone's identity asks before replacing it.
@MainActor struct ChangingPhonesSections: View {
    @Environment(AppModel.self) private var model
    @State private var replacing: AppModel.SyncedIdentityConflict?

    var body: some View {
        Section {
            Toggle("Include in backup", isOn: includeInBackup)
        } footer: {
            Text(ChangingPhonesText.backup)
        }
        Section {
            Toggle("Keep my identity in iCloud Keychain", isOn: iCloudKeychain)
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text(ChangingPhonesText.iCloudKeychain)
                if model.settings.iCloudKeychainIdentity, let conflict = model.syncedIdentityConflict {
                    Text(ChangingPhonesText.conflict(conflict.name))
                        .foregroundStyle(Theme.warning)
                }
            }
        }
        .confirmationDialog("Replace the identity in iCloud Keychain?", isPresented: replacingPresented,
                            titleVisibility: .visible, presenting: replacing) { _ in
            Button("Replace", role: .destructive) {
                Task {
                    await apply {
                        try await model.setICloudKeychainIdentity(true, replacingOther: true)
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { conflict in
            Text(replaceMessage(conflict))
        }
    }

    private func replaceMessage(_ conflict: AppModel.SyncedIdentityConflict) -> String {
        if let name = conflict.name {
            return String(localized: "iCloud Keychain holds the identity of \(name), from another iPhone. That iPhone keeps working, but it can no longer be restored from iCloud Keychain.")
        }
        return String(localized: "iCloud Keychain holds another identity, from another iPhone. That iPhone keeps working, but it can no longer be restored from iCloud Keychain.")
    }

    private var replacingPresented: Binding<Bool> {
        Binding(get: { replacing != nil }, set: { shown in
            if !shown {
                replacing = nil
            }
        })
    }

    private var includeInBackup: Binding<Bool> {
        Binding(
            get: { model.settings.includeInBackup },
            set: { on in
                Task {
                    await apply {
                        try await model.setIncludeInBackup(on)
                    }
                }
            })
    }

    private var iCloudKeychain: Binding<Bool> {
        Binding(
            get: { model.settings.iCloudKeychainIdentity },
            set: { on in
                Task {
                    do {
                        try await model.setICloudKeychainIdentity(on)
                    } catch let conflict as AppModel.SyncedIdentityConflict {
                        replacing = conflict
                    } catch {
                        model.error = AppError(error)
                    }
                }
            })
    }

    private func apply(_ change: () async throws -> Void) async {
        do {
            try await change()
        } catch {
            model.error = AppError(error)
        }
    }
}

/// The one-time sheet an owner from before 1.1 sees: both ways across,
/// explained, both left as they were until changed. Dismissing it in any way
/// records that it was shown.
@MainActor struct ChangingPhonesSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Keep Hatband when you change phones")
                        .font(.title2.bold())
                    Text("Hatband keeps everything on this iPhone, so a new one starts empty unless you choose a way across. Both are off until you turn them on, and both can be changed later in Settings. An export from Settings works either way.")
                        .foregroundStyle(.secondary)
                }
                ChangingPhonesSections()
            }
            .grounded()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .close) {
                        dismiss()
                    }
                }
            }
        }
    }
}
