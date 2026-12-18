import Foundation
import SwiftUI

/// The passphrase sheet for `pendingImport`. Restores while onboarding,
/// merges otherwise; shows what came in.
@MainActor struct ImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var passphrase = ""
    @State private var working = false
    @State private var problem: String?
    @State private var summary: AppModel.ImportSummary?
    /// The mode a run used; `phase` moves on once a restore succeeds.
    @State private var ranMode: AppModel.ImportMode?

    private var mode: AppModel.ImportMode {
        ranMode ?? (model.phase == .onboarding ? .restore : .merge)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let summary {
                    summarySection(summary)
                } else {
                    entrySection
                }
            }
            .grounded()
            .navigationTitle(mode == .restore ? LocalizedStringKey("Restore") : LocalizedStringKey("Merge"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Group {
                        if summary == nil {
                            Button("Cancel", role: .cancel) {
                                dismiss()
                            }
                        } else {
                            Button(role: .close) {
                                dismiss()
                            }
                        }
                    }
                    .disabled(working)
                }
            }
        }
        .interactiveDismissDisabled(working)
    }

    private var entrySection: some View {
        Group {
            Section {
                Text(mode == .restore
                     ? "This export becomes this iPhone's Hatband: card, personas, signing seed and the people you had scanned."
                     : "Your identity here stays. Personas and people from the export are added; a newer copy of a person replaces an older one, and meetings are combined.")
                    .foregroundStyle(.secondary)
            }
            Section("Passphrase") {
                PassphraseField("The words you were given", text: $passphrase)
            }
            Section {
                Button(ImportSheet.runTitle(working: working, mode: mode)) {
                    run()
                }
                .disabled(working || passphrase.isEmpty)
                if let problem {
                    Text(problem)
                        .foregroundStyle(Theme.danger)
                }
            }
        }
    }

    private func summarySection(_ summary: AppModel.ImportSummary) -> some View {
        Group {
            Section(mode == .restore ? LocalizedStringKey("Restored") : LocalizedStringKey("Merged")) {
                LabeledContent("Personas", value: summary.personas.formatted())
                LabeledContent("People", value: summary.people.formatted())
                LabeledContent("Meetings", value: summary.encounters.formatted())
                if summary.keyChanges > 0 {
                    LabeledContent("Keys kept", value: summary.keyChanges.formatted())
                }
            }
            if summary.keyChanges > 0 {
                Section {
                    Text("For \(summary.keyChanges) of these people the export carried a different key. The key pinned on this iPhone stays; their card was not replaced.", comment: "Plural: the number of people")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private static func runTitle(working: Bool, mode: AppModel.ImportMode) -> LocalizedStringKey {
        if working {
            return "Opening…"
        }
        return mode == .restore ? "Restore" : "Merge"
    }

    private func run() {
        guard let data = model.pendingImport else { return }
        let mode = mode
        let passphrase = passphrase
        ranMode = mode
        working = true
        problem = nil
        Task {
            do {
                summary = try await model.importData(data, passphrase: passphrase, mode: mode)
            } catch {
                problem = AppError(error).message
            }
            working = false
        }
    }
}
