import Contacts
import HatbandCore
import SwiftUI
import UniformTypeIdentifiers

/// "Name and address?": continue as the identity iCloud Keychain holds, type
/// it in, pick from Contacts, or restore from an export; then how Hatband
/// should move to a new phone. Continue calls `finishOnboarding`.
@MainActor struct OnboardingView: View {
    private enum Door {
        case type
    }

    @Environment(AppModel.self) private var model
    @State private var profile = Profile()
    @State private var door: Door?
    @State private var name = ""
    @State private var company = ""
    @State private var phone = ""
    @State private var email = ""
    @State private var problem: String?
    @State private var appLock = false
    @State private var lockAvailable = false
    @State private var pickingContact = false
    @State private var importing = false
    @State private var includeInBackup = false
    @State private var iCloudKeychain = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Name and address?")
                        .font(.title2.bold())
                    Text("Only what you choose goes on your card, and it stays on this iPhone.")
                        .foregroundStyle(.secondary)
                }
                if let synced = model.syncedIdentity {
                    Section {
                        Button("Continue as \(synced.name)") {
                            continueAsSynced()
                        }
                    } footer: {
                        Text("Your card, personas and signing seed from iCloud Keychain, with the same keys, so the people who have your card see no change. The people you had scanned come only from a backup or an export.")
                    }
                }
                Section("Start with") {
                    Button("Type it in") {
                        door = .type
                    }
                    Button("Pick from Contacts") {
                        pickingContact = true
                    }
                    Button("Restore from export") {
                        importing = true
                    }
                }
                if door == .type {
                    Section("Your card") {
                        TextField("Name", text: $name)
                            .textContentType(.name)
                        TextField("Company", text: $company)
                            .textContentType(.organizationName)
                        TextField("Phone, +353 87 123 4567", text: $phone)
                            .textContentType(.telephoneNumber)
                            .keyboardType(.phonePad)
                        TextField("Email", text: $email)
                            .textContentType(.emailAddress)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                    }
                }
                Section {
                    Toggle("Lock scanned people behind Face ID or passcode", isOn: $appLock)
                        .disabled(!lockAvailable)
                } footer: {
                    Text(lockAvailable
                         ? "Showing your own card never asks."
                         : "Set a passcode on this iPhone first. Showing your own card never asks.")
                }
                Section {
                    Toggle("Include in backup", isOn: $includeInBackup)
                } header: {
                    Text("When you change phones")
                } footer: {
                    Text(ChangingPhonesText.backup)
                }
                Section {
                    Toggle("Keep my identity in iCloud Keychain", isOn: $iCloudKeychain)
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(ChangingPhonesText.iCloudKeychain)
                        if iCloudKeychain, let synced = model.syncedIdentity {
                            Text("This replaces the identity of \(synced.name) in iCloud Keychain. An iPhone still using it keeps working.")
                                .foregroundStyle(Theme.warning)
                        }
                    }
                }
                Section {
                    Button("Continue") {
                        finish()
                    }
                    .disabled(door == nil)
                    if let problem {
                        Text(problem)
                            .foregroundStyle(Theme.danger)
                    }
                }
            }
            .grounded()
            .navigationTitle("Hatband")
        }
        .onAppear {
            lockAvailable = model.canUseAppLock()
            appLock = lockAvailable
        }
        .sheet(isPresented: $pickingContact) {
            ContactPicker { contact in
                profile = ContactImport.profile(from: contact, into: profile)
                name = profile.name ?? ""
                company = profile.company ?? ""
                // A number Contacts holds in national form does not normalise;
                // show it so "use the international form" lands on something.
                phone = profile.phone ?? ContactImport.rawPhone(from: contact) ?? ""
                email = profile.email ?? ""
                door = .type
            }
            .privacyCovered()
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.hatbandExport]) { result in
            restore(result)
        }
    }

    private func finish() {
        guard let committed = committedProfile() else { return }
        do {
            try model.finishOnboarding(profile: committed, appLock: appLock, includeInBackup: includeInBackup,
                                       iCloudKeychain: iCloudKeychain)
        } catch {
            model.error = AppError(error)
        }
    }

    private func continueAsSynced() {
        do {
            try model.continueAsSyncedIdentity()
        } catch {
            model.error = AppError(error)
        }
    }

    /// The typed fields over whatever Contacts supplied, each normalised.
    private func committedProfile() -> Profile? {
        var result = profile
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, FieldValidator.name(trimmedName, limits: .file).isAccepted else {
            problem = "A name is needed, up to 64 bytes."
            return nil
        }
        result.name = trimmedName
        let trimmedCompany = company.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedCompany.isEmpty {
            result.company = nil
        } else {
            guard FieldValidator.company(trimmedCompany, limits: .file).isAccepted else {
                problem = "The company name is too long."
                return nil
            }
            result.company = trimmedCompany
        }
        if phone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result.phone = nil
        } else {
            guard let normalized = try? Normalize.phone(phone) else {
                problem = "Check the phone number. Use the international form, starting with +."
                return nil
            }
            result.phone = normalized
        }
        if email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result.email = nil
        } else {
            guard let normalized = try? Normalize.email(email) else {
                problem = "Check the email address."
                return nil
            }
            result.email = normalized
        }
        problem = nil
        return result
    }

    private func restore(_ result: Result<URL, any Error>) {
        switch result {
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer {
                if scoped {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            do {
                model.pendingImport = try BoundedFile.read(url, limit: BoundedFile.export)
            } catch {
                model.error = AppError(error)
            }
        case .failure(let error):
            model.error = AppError(error)
        }
    }
}
