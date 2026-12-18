import Accessibility
import HatbandCore
import SwiftUI

/// What a received card says, before anything is saved: each field with
/// its warning and a switch, what was left out, the outcome against People,
/// and the meeting: a coarse location, a place, a note, tags. A card that is
/// not Hatband's says it is not signed, and its fields are editable text.
/// Location is asked for once, when Save is tapped with it on, never before.
@MainActor struct ReviewSheet: View {
    let review: Review
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var items: [Review.Item]
    /// The editable fields of a card that is not Hatband's.
    @State private var draft: ForeignDraft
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
        _draft = State(initialValue: review.foreign ?? ForeignDraft())
        _useLocation = State(initialValue: review.source.isInPerson)
    }

    var body: some View {
        NavigationStack {
            Form {
                headerSection
                outcomeSection
                if review.foreign != nil {
                    foreignFieldsSection
                } else {
                    fieldsSection
                }
                if !review.dropped.isEmpty {
                    droppedSection
                }
                meetingSection
                tagsSection
            }
            .grounded()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) {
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
                    Button("Save", role: .confirm) {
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

    @ViewBuilder private var headerSection: some View {
        if let unsigned = review.source.notSignedText {
            Section {
                Label(unsigned, systemImage: "exclamationmark.shield")
                    .foregroundStyle(Theme.warning)
                Text("Nobody vouches for these details. Check them, and change anything that was read wrong. Hatband keeps this person apart from anyone whose signed card you scan.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if review.source == .paperCard {
                    Text("The photo was read on this iPhone and is already gone.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            signedHeaderSection
        }
    }

    private var signedHeaderSection: some View {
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
                Text(DayText.issued(review.card.issuedDay))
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
            if !review.lookalikes.isEmpty {
                Text(ReviewSheet.lookalikeText(review.lookalikes))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if ReviewSheet.offersMeetingOnly(review.outcome) {
                Picker("Newer card", selection: $updateCard) {
                    Text("Update Card").tag(true)
                    Text("Add Meeting Only").tag(false)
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

    /// Every field of a card that is not Hatband's, as text to correct, with
    /// what the screening says under it. A paper card's name, title and
    /// company offer the other lines that could have been them.
    private var foreignFieldsSection: some View {
        let judged = draft.judged(limits: review.source.limits)
        return Section {
            editRow(.name, String(localized: "Name"), $draft.name, judged)
            editRow(.pronouns, String(localized: "Pronouns"), $draft.pronouns, judged)
            editRow(.title, String(localized: "Title"), $draft.title, judged)
            editRow(.company, String(localized: "Company"), $draft.company, judged)
            editRow(.phone, String(localized: "Phone"), $draft.phone, judged, entry: .phone)
            ForEach(draft.otherPhones.indices, id: \.self) { index in
                editRow(.otherPhone(index), String(localized: "Phone \(index + 2)"), $draft.otherPhones[index], judged,
                        entry: .phone)
            }
            editRow(.email, String(localized: "Email"), $draft.email, judged, entry: .email)
            ForEach(draft.otherEmails.indices, id: \.self) { index in
                editRow(.otherEmail(index), String(localized: "Email \(index + 2)"), $draft.otherEmails[index], judged,
                        entry: .email)
            }
            editRow(.website, String(localized: "Website"), $draft.website, judged, entry: .url)
            ForEach(draft.otherWebsites.indices, id: \.self) { index in
                editRow(.otherWebsite(index), String(localized: "Website \(index + 2)"), $draft.otherWebsites[index],
                        judged, entry: .url)
            }
            editRow(.note, String(localized: "Note"), $draft.note, judged, entry: .lines)
        } header: {
            Text("Card")
        } footer: {
            if judged.isEmpty {
                Text("Nothing here can be saved yet.")
            } else {
                Text("A blank field is not saved.")
            }
        }
    }

    private enum Entry {
        case text, phone, email, url, lines
    }

    private func editRow(_ key: ForeignDraft.Key, _ label: String, _ text: Binding<String>,
                         _ judged: ForeignDraft.Judged, entry: Entry = .text) -> some View {
        let options = ReviewSheet.otherReadings(for: key, current: text.wrappedValue, original: review.foreign)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Spacer()
                if !options.isEmpty {
                    Menu {
                        ForEach(options, id: \.self) { option in
                            Button(option) {
                                text.wrappedValue = option
                            }
                        }
                    } label: {
                        Label("Other Readings", systemImage: "text.line.magnify")
                            .font(.caption)
                    }
                    .accessibilityLabel(String(localized: "Other readings for \(label)"))
                }
            }
            TextField(label, text: text, axis: entry == .lines ? .vertical : .horizontal)
                .keyboardType(ReviewSheet.keyboard(entry))
                .textInputAutocapitalization(entry == .text || entry == .lines ? .words : .never)
                .autocorrectionDisabled()
            switch judged.messages[key] {
            case .problem(let reason)?:
                Text("Not saved: \(reason)")
                    .font(.caption)
                    .foregroundStyle(Theme.danger)
            case .warning(let warning)?:
                Text(warning)
                    .font(.caption)
                    .foregroundStyle(Theme.warning)
            case nil:
                EmptyView()
            }
        }
        // The menu is a button; without this the separator starts under it.
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    private static func keyboard(_ entry: Entry) -> UIKeyboardType {
        switch entry {
        case .text, .lines: .default
        case .phone: .phonePad
        case .email: .emailAddress
        case .url: .URL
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
                    Label("Allow Location in Settings", systemImage: "gear")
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
            if let new = change.new {
                Text(new)
            } else {
                Text("Removed")
            }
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
                                    updateCard: updateCard,
                                    draftChanged: review.foreign.map { $0 != draft } ?? false)
    }

    nonisolated static func hasEdits(items: [Review.Item], original: [Review.Item], label: String, note: String,
                                     tagText: String, tags: [String], acceptNewKey: Bool, updateCard: Bool,
                                     draftChanged: Bool = false) -> Bool {
        let typed = [label, note, tagText].contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return typed || !tags.isEmpty || items != original || acceptNewKey || !updateCard || draftChanged
    }

    private var canSave: Bool {
        if case .rejected = review.outcome {
            return false
        }
        if review.foreign != nil, draft.judged(limits: review.source.limits).isEmpty {
            return false
        }
        return !saving
    }

    private var title: String {
        guard review.foreign != nil else { return review.card.displayName }
        let name = ForeignDraft.trim(draft.name)
        return name.isEmpty ? String(localized: "Unnamed", comment: "A card with no name on it") : name
    }

    private var signatureText: String {
        switch review.signature {
        case .valid: return String(localized: "Signed by the card's key")
        case .invalid: return String(localized: "The signature does not verify")
        case .unsigned: return String(localized: "Unsigned card")
        case .compact: return String(localized: "Lock Screen card")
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
        if review.foreign != nil {
            accepted = Review.make(foreign: draft, source: review.source, people: model.people,
                                   personaID: review.card.personaID, issuedDay: review.card.issuedDay, id: review.id)
        } else {
            accepted.items = items
            accepted.updateCard = updateCard
        }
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

    /// The hint that someone already in People may be this person, on the
    /// other side of the signed/unsigned line.
    nonisolated static func lookalikeText(_ names: [String]) -> String {
        let list = names.formatted(.list(type: .and))
        return String(localized: "Looks like \(list), already in People. One of the two is not signed, so Hatband keeps them as separate people.")
    }

    /// What a field's menu offers: the field's first reading and the
    /// others, less what it holds now.
    nonisolated static func otherReadings(for key: ForeignDraft.Key, current: String, original: ForeignDraft?) -> [String] {
        guard let original, let alternatives = original.alternatives[key] else { return [] }
        var seen = Set([current])
        return ([original.text(for: key)] + alternatives).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Only a newer card from someone known offers "Add Meeting Only".
    nonisolated static func offersMeetingOnly(_ outcome: Merge.Outcome) -> Bool {
        if case .update = outcome {
            return true
        }
        return false
    }

    /// Hundredths of a degree, and the radius in the reader's own units:
    /// kilometres or miles, as the locale measures a road.
    nonisolated static func coordinateText(_ fix: Fix, locale: Locale = .current) -> String {
        let degrees = FloatingPointFormatStyle<Double>(locale: locale).precision(.fractionLength(2))
        let latitude = (Double(fix.latitudeHundredths) / 100).formatted(degrees)
        let longitude = (Double(fix.longitudeHundredths) / 100).formatted(degrees)
        let kilometres = Double(max(1, (fix.accuracyMetres + 500) / 1000))
        let radius = Measurement(value: kilometres, unit: UnitLength.kilometers)
            .formatted(.measurement(width: .abbreviated, usage: .road).locale(locale))
        return String(localized: "\(latitude), \(longitude) (±\(radius))", comment: "Latitude, longitude and how far off they may be")
    }
}
