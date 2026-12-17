import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// `.recovery`: the card and the people came across, the seed that signs the
/// card did not. Three ways on — wait for iCloud Keychain, an export of this
/// identity, or a new identity that keeps the people — and Erase.
@MainActor struct RecoveryView: View {
    @Environment(AppModel.self) private var model
    @State private var importing = false
    @State private var exportData: Data?
    @State private var passphrase = ""
    @State private var working = false
    @State private var problem: String?
    @State private var confirmingNew = false
    @State private var confirmingErase = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Your signing identity is missing")
                        .font(.title2.bold())
                    Text("Your card and the people you have scanned are here, but the seed that signs your card stayed on the iPhone they came from. Without it Hatband cannot show or share your card.")
                        .foregroundStyle(.secondary)
                    Button(working ? "Checking…" : "Check again") {
                        run { await model.checkRecoveryAgain() }
                    }
                    .disabled(working)
                } footer: {
                    Text("If you kept your identity in iCloud Keychain, it can take a few minutes to arrive on a new iPhone.")
                }
                Section {
                    if exportData == nil {
                        Button("Choose an export…") {
                            importing = true
                        }
                    } else {
                        PassphraseField("The words you were given", text: $passphrase)
                        Button(working ? "Opening…" : "Restore") {
                            restore()
                        }
                        .disabled(working || passphrase.isEmpty)
                    }
                    if let problem {
                        Text(problem)
                            .foregroundStyle(Theme.danger)
                    }
                } header: {
                    Text("Restore from export")
                } footer: {
                    Text("An export made on your old iPhone holds the seed. Its personas and people are combined with what is here.")
                }
                Section {
                    Button("Start a new identity, keep my people") {
                        confirmingNew = true
                    }
                    .disabled(working)
                } footer: {
                    Text("Your personas keep their names and fields but are signed with new keys. Everyone who has your card will see a warning that your key changed the next time they scan it.")
                }
                Section {
                    Button("Erase everything", role: .destructive) {
                        confirmingErase = true
                    }
                    .disabled(working)
                }
            }
            .grounded()
            .navigationTitle("Hatband")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.hatbandExport]) { result in
            receive(result)
        }
        .confirmationDialog("Start a new identity?", isPresented: $confirmingNew, titleVisibility: .visible) {
            Button("Start a new identity", role: .destructive) {
                run {
                    do {
                        try await model.startNewIdentity()
                    } catch {
                        model.error = AppError(error)
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("People who have your card will see a key change on your next card, and have to accept it. Restore from an export instead if you have one.")
        }
        .confirmationDialog("Erase everything?", isPresented: $confirmingErase, titleVisibility: .visible) {
            Button("Erase", role: .destructive) {
                run { await model.eraseEverything() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your card, personas and every person you have scanned leave this iPhone. This cannot be undone.")
        }
    }

    private func run(_ work: @escaping @MainActor () async -> Void) {
        working = true
        Task {
            await work()
            working = false
        }
    }

    private func restore() {
        guard let data = exportData else { return }
        let passphrase = passphrase
        problem = nil
        run {
            do {
                _ = try await model.importData(data, passphrase: passphrase, mode: .restore)
            } catch {
                let failure = AppError(error)
                problem = failure == .wrongPassphrase
                    ? String(localized: "Wrong passphrase, or the file was changed. Check the words and try again.")
                    : failure.message
            }
        }
    }

    private func receive(_ result: Result<URL, any Error>) {
        switch result {
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer {
                if scoped {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            do {
                exportData = try BoundedFile.read(url, limit: BoundedFile.export)
                problem = nil
            } catch {
                model.error = AppError(error)
            }
        case .failure(let error):
            model.error = AppError(error)
        }
    }
}
