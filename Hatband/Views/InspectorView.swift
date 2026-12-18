import HatbandCore
import SwiftUI

/// "What's in this QR": every field of the exact card on the Card tab,
/// its envelope, and its size.
@MainActor struct InspectorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The card on show, rebuilt when `inspectedKey` changes and never in
    /// `body`: building it reads the seed and signs.
    @State private var shown: MeasuredCard?

    var body: some View {
        NavigationStack {
            List {
                if model.selectedPersona == nil {
                    Text("Add a persona to show a card.")
                } else if let shown {
                    sections(shown)
                }
            }
            .grounded()
            .navigationTitle("What's in This QR")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .close) {
                        dismiss()
                    }
                }
            }
        }
        .onChange(of: inspectedKey, initial: true) { _, _ in
            shown = model.selectedPersona.map { model.measure($0, form: .fullQR) }
        }
    }

    /// What the shown card depends on; nil without a persona.
    private var inspectedKey: BudgetKey? {
        model.selectedPersona.map { model.budgetKey(for: $0) }
    }

    @ViewBuilder private func sections(_ shown: MeasuredCard) -> some View {
        if let card = shown.card {
            Section("Fields") {
                if let name = card.name {
                    row("Name", name)
                }
                if let pronouns = card.pronouns {
                    row("Pronouns", pronouns)
                }
                if let title = card.title {
                    row("Title", title)
                }
                if let company = card.company {
                    row("Company", company)
                }
                ForEach(Links.rows(for: card)) { link in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(link.label)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if link.mono {
                            MonoText(link.text)
                        } else {
                            Text(link.text)
                        }
                        if let domain = link.domain {
                            Text(domain)
                                .font(.caption2)
                                .foregroundStyle(Theme.tertiary)
                        }
                    }
                }
            }
            Section("Envelope") {
                row("Persona id", Hex.string(card.personaID), mono: true)
                row("Issued", DayText.issued(card.issuedDay), mono: true)
                row("Sequence", card.seq.formatted())
                row("Colour", Palette.color(at: card.color).name)
                if card.flags.contains(.alias) {
                    row("Alias", String(localized: "This card belongs to an alias persona."))
                }
                if card.flags.contains(.photoAvailable) {
                    row("Photo", String(localized: "Not in the code; carried by file and link shares."))
                }
                if let key = card.publicKey {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Signing key fingerprint")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        FingerprintText(bytes: KeyFingerprint(publicKey: key)?.full ?? key)
                    }
                }
                row("Signature", card.signatureIsValid
                    ? String(localized: "Valid, made on this iPhone.") : String(localized: "None."))
            }
            Section("Size") {
                if let budget = shown.budget {
                    row("Size", ByteMeter.bytesText(budget))
                    row("Characters in the link", budget.characters.formatted())
                    row("QR version", budget.version.map { String($0) } ?? String(localized: "Too big for any QR code."))
                    ByteMeter(budget: budget, form: .fullQR, showsBytes: true)
                }
            }
        } else {
            Text(shown.problem?.message ?? String(localized: "No card."))
        }
    }

    private func row(_ label: LocalizedStringKey, _ value: String, mono: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            if mono {
                MonoText(value)
            } else {
                Text(value)
            }
        }
    }
}
