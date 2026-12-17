import Accessibility
import HatbandCore
import SwiftUI

/// What a received card says, before anything is saved: each field with
/// its warning and a switch, what was left out, the outcome against People,
/// and the meeting: a coarse location, a place, a note, tags.
/// Location is asked for once, when Save is tapped with it on, never before.
@MainActor struct ReviewSheet: View {
    let review: Review
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var items: [Review.Item]
    @State private var useLocation: Bool
    @State private var locating = false
    /// Read once when the sheet appears: a refusal cannot change while it is up
    /// without the app going to the background and back.
    @State private var refused = false
    @State private var label = ""
    @State private var note = ""
    @State private var tagText = ""
    @State private var tags: [String] = []
    @State private var acceptNewKey = false
    /// For a newer card from someone known: replace the stored card, or
    /// keep it and add the meeting alone.
    @State private var updateCard = true
    @State private var saving = false
    @State private var confirmingDiscard = false
    /// What event mode filled in when the sheet appeared; typing over it is
    /// an edit, leaving it is not.
    @State private var prefill: EventMode.Prefill?

    init(review: Review) {
        self.review = review
        _items = State(initialValue: review.items)
        _useLocation = State(initialValue: review.source.isInPerson)
    }

    var body: some View {
        NavigationStack {
            Form {
                headerSection
                outcomeSection
                fieldsSection
                if !review.dropped.isEmpty {
                    droppedSection
                }
                meetingSection
                tagsSection
            }
            .grounded()
            .navigationTitle(review.card.name ?? "Card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasEdits {
                            confirmingDiscard = true
                        } else {
                            dismiss()
                        }
                    }
                    .confirmationDialog("Discard this card?", isPresented: $confirmingDiscard,
                                        titleVisibility: .visible) {
                        Button("Discard", role: .destructive) {
                            dismiss()
                        }
                        Button("Keep Editing", role: .cancel) {}
                    } message: {
                        Text("The card is not saved, and nor is what you typed for this meeting.")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save()
                    }
                    .disabled(!canSave)
                }
            }
            .onAppear(perform: prefillFromEvent)
        }
        // A swipe down would take the typed place, note and tags with it.
        .interactiveDismissDisabled(hasEdits)
        .onAppear { refused = Location.isRefused }
    }

    // MARK: - Sections

    private var headerSection: some View {
        Section {
            Label(signatureText, systemImage: signatureSymbol)
            if review.signature == .compact {
                Text("Lock Screen card. Ask for the full card for keys.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Text("Issued")
                Spacer()
                Text(CivilDay.text(review.card.issuedDay))
                    .font(Theme.mono)
                    .foregroundStyle(Theme.tertiary)
            }
        }
    }

    @ViewBuilder private var outcomeSection: some View {
        Section {
            switch review.outcome {
            case .new:
                Label("New person", systemImage: "person.badge.plus")
            case .encounterOnly:
                Label("Already in People. This adds a meeting.", systemImage: "person.crop.circle.badge.checkmark")
            case .update(let changes):
                Label("Newer card from someone you know", systemImage: "arrow.triangle.2.circlepath")
                ForEach(Array(changes.enumerated()), id: \.offset) { entry in
                    changeRow(entry.element)
                }
            case .keyChanged:
                Label("Different key", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Theme.danger)
                Text("This card is signed by a key that is not the one you have for this person. Someone may be pretending to be them, or they may have a new phone. Check with them before trusting it.")
                    .font(.footnote)
                Toggle("Trust new key", isOn: $acceptNewKey)
            case .rejected(let reason):
                Label(reason, systemImage: "xmark.octagon")
                    .foregroundStyle(Theme.danger)
            }
            if ReviewSheet.offersMeetingOnly(review.outcome) {
                Picker("Newer card", selection: $updateCard) {
                    Text("Update card").tag(true)
                    Text("Add meeting only").tag(false)
                }
                // Not segmented: it does not reflow, and at accessibility sizes a
                // choice about overwriting someone's stored card became "Upda…".
                .pickerStyle(.inline)
                .labelsHidden()
                if !updateCard {
                    Text("The card you have stays as it is; only this meeting is added.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var fieldsSection: some View {
        Section("Card") {
            if items.isEmpty {
                Text("Nothing but an id.")
                    .foregroundStyle(.secondary)
            }
            ForEach($items) { $item in
                Toggle(isOn: $item.included) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.label)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(item.value)
                            .font(ReviewSheet.isMono(item.id) ? Theme.mono : .body)
                            // The mono values are keys and fingerprints, which is what
                            // this sheet exists to have you approve; three lines of an
                            // SSH key at large text is fifteen characters.
                            .lineLimit(ReviewSheet.isMono(item.id) ? nil : 3)
                        if case .warning(let warning) = item.verdict {
                            Text(warning)
                                .font(.caption)
                                .foregroundStyle(Theme.warning)
                        }
                    }
                }
            }
        }
    }

    private var droppedSection: some View {
        Section("Left out") {
            ForEach(review.dropped, id: \.self) { entry in
                Text(entry)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var meetingSection: some View {
        Section("Meeting") {
            Toggle(isOn: $useLocation) {
                Label(locationText, systemImage: "location")
            }
            // The camera path explains itself and links to Settings when it is
            // refused; location said "No location" and left the reader nowhere.
            if useLocation, refused, let url = URL(string: UIApplication.openSettingsURLString) {
                Link(destination: url) {
                    Label("Allow location in Settings", systemImage: "gear")
                        .underline()
                        .font(.subheadline)
                }
            }
            TextField("Where (a place or an event)", text: $label)
            TextField("Note", text: $note)
        }
    }

    private var tagsSection: some View {
        Section("Tags") {
            TagEditor(tags: $tags, text: $tagText, suggestions: model.tagNames)
        }
    }

    private func changeRow(_ change: Merge.Change) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(change.label)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let old = change.old {
                Text(old)
                    .strikethrough()
                    .foregroundStyle(.secondary)
            }
            Text(change.new ?? "Removed")
        }
    }

    // MARK: - State

    /// Event mode's place and tag, once, when the sheet first appears.
    private func prefillFromEvent() {
        guard prefill == nil else { return }
        let start = EventMode.prefill(model.settings.activeEvent)
        (label, tags, prefill) = (start.label, start.tags, start)
    }

    /// Anything the reader has chosen or typed. Cancel asks before throwing
    /// it away, and a swipe down is refused; an untouched sheet goes at once.
    /// What event mode filled in and was left alone is not an edit.
    private var hasEdits: Bool {
        let typed = EventMode.typed(label: label, tags: tags, over: prefill ?? .none)
        return ReviewSheet.hasEdits(items: items, original: review.items, label: typed.label, note: note,
                                    tagText: tagText, tags: typed.tags, acceptNewKey: acceptNewKey,
                                    updateCard: updateCard)
    }

    nonisolated static func hasEdits(items: [Review.Item], original: [Review.Item], label: String, note: String,
                                     tagText: String, tags: [String], acceptNewKey: Bool, updateCard: Bool) -> Bool {
        let typed = [label, note, tagText].contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return typed || !tags.isEmpty || items != original || acceptNewKey || !updateCard
    }

    private var canSave: Bool {
        if case .rejected = review.outcome {
            return false
        }
        return !saving
    }

    private var signatureText: String {
        switch review.signature {
        case .valid: return "Signed by the card's key"
        case .invalid: return "The signature does not verify"
        case .unsigned: return "Unsigned card"
        case .compact: return "Lock Screen card"
        }
    }

    private var signatureSymbol: String {
        switch review.signature {
        case .valid: return "checkmark.seal"
        case .invalid: return "xmark.seal"
        case .unsigned: return "seal"
        case .compact: return "lock.iphone"
        }
    }

    private var locationText: String {
        guard useLocation else { return String(localized: "Note where you met") }
        if refused { return String(localized: "Location is off for Hatband") }
        if locating {
            return String(localized: "Finding a rough location…")
        }
        return String(localized: "Roughly where you are, when you save")
    }

    /// The fix is asked for here and only here: the README and the location
    /// prompt both say Hatband notes where you were when you save, and a
    /// sheet that located itself on appearing had already asked before the
    /// reader decided anything, a card they then cancelled included.
    private func save() {
        guard !saving else { return }
        saving = true
        tags = TagEditor.adding(tagText, to: tags)
        tagText = ""
        var accepted = review
        accepted.items = items
        accepted.updateCard = updateCard
        let wantsFix = useLocation
        let place = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let chosenTags = tags
        let trustNewKey = acceptNewKey
        let locate = ReviewSheet.meetingFix
        Task {
            locating = wantsFix
            if wantsFix {
                AccessibilityNotification.Announcement(String(localized: "Finding a rough location")).post()
            }
            let fix = await ReviewSheet.fixForSave(useLocation: wantsFix, locate: locate)
            locating = false
            do {
                try await model.save(accepted, fix: fix, label: place, note: text, tags: chosenTags,
                                     acceptNewKey: trustNewKey)
            } catch {
                model.error = AppError(error)
            }
            saving = false
        }
    }

    /// Where the sheet gets its one coarse fix. A test swaps in a counter to
    /// see when the sheet asks.
    static var meetingFix: @MainActor () async -> Fix? = { await Location.coarseFix() }

    /// One fix when the reader chose to note the place, none otherwise.
    nonisolated static func fixForSave(useLocation: Bool, locate: @MainActor () async -> Fix?) async -> Fix? {
        guard useLocation else { return nil }
        return await locate()
    }

    // MARK: - Formatting

    nonisolated static func isMono(_ id: String) -> Bool {
        id == CardFields.ssh || id == CardFields.gpgFingerprint || id == CardFields.signal
    }

    /// Only a newer card from someone known offers "Add meeting only".
    nonisolated static func offersMeetingOnly(_ outcome: Merge.Outcome) -> Bool {
        if case .update = outcome {
            return true
        }
        return false
    }

    /// Hundredths of a degree and a kilometre radius.
    nonisolated static func coordinateText(_ fix: Fix) -> String {
        let latitude = Double(fix.latitudeHundredths) / 100
        let longitude = Double(fix.longitudeHundredths) / 100
        let kilometres = max(1, (fix.accuracyMetres + 500) / 1000)
        return "\(latitude), \(longitude) (±\(kilometres) km)"
    }
}
