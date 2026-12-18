import HatbandCore
import SwiftUI

/// One persona: label, display name, colour, the profile channels it
/// shares (or, for an alias, its own profile), up to two Lock Screen
/// channels, and live meters for both codes. Done commits through
/// `AppModel.update(_:)`, which bumps `seq` only when something changed.
@MainActor struct PersonaEditorView: View {
    /// A colour swatch's tap target, the HIG minimum, and the disc in it.
    nonisolated static let swatchTarget: CGFloat = 44
    nonisolated static let swatchDiameter: CGFloat = 28

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let personaID: [UInt8]
    @State private var draft: Persona?
    @State private var problem: String?
    /// Kept when the Alias toggle goes off, so turning it back on restores
    /// what was typed instead of an empty profile.
    @State private var stashedAlias: Profile?
    @State private var saving = false
    /// The persona as it was loaded, to tell a real edit from none at all.
    @State private var original: Persona?
    /// Set by Done, so leaving afterwards does not write a second time.
    @State private var saved = false
    /// The two meters, rebuilt when `meterKey` changes and never in `body`:
    /// measuring reads the seed and signs.
    @State private var meters: [CardForm: MeasuredCard] = [:]
    /// Advances on every Done refused: the error haptic and the scroll.
    @State private var refusals = 0
    /// The alias editor is pushed over this screen. Pushing it makes this
    /// screen disappear, and that is not leaving: the alias has no name yet,
    /// so judging the draft then raised "An alias needs a name" before the
    /// field to type it in had even appeared.
    @State private var showingAliasDetails = false

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                // At the top, where Done scrolls: at the foot of a long form it
                // sat out of sight, and Done seemed to do nothing.
                if let problem {
                    Section {
                        Text(problem)
                            .foregroundStyle(Theme.danger)
                    }
                    .id(PersonaEditorView.problemRow)
                }
                if let bound = Binding($draft) {
                    sections(bound)
                } else {
                    Text("This persona is gone.")
                }
            }
            .onChange(of: refusals) { _, _ in
                // A turn later, so the row just inserted is there to scroll to.
                Task {
                    withAnimation {
                        proxy.scrollTo(PersonaEditorView.problemRow, anchor: .top)
                    }
                }
            }
        }
        .sensoryFeedback(.error, trigger: refusals)
        .grounded()
        .navigationTitle(draft?.label ?? String(localized: "Persona"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", role: .confirm) {
                    save()
                }
                .disabled(saving || draft == nil)
            }
        }
        .onAppear {
            if draft == nil {
                let found = model.personas.first { $0.id == personaID }
                draft = found
                original = found
            }
            model.route.editingPersona = personaID
        }
        .onDisappear {
            // Covered by the alias editor, not left: it comes back here.
            if showingAliasDetails {
                return
            }
            if model.route.editingPersona == personaID {
                model.route.editingPersona = nil
            }
            commitOnLeaving()
        }
        .navigationDestination(isPresented: $showingAliasDetails) {
            ProfileEditorView(alias: draft?.aliasProfile ?? Profile()) { edited in
                draft?.aliasProfile = edited
            }
        }
        .onChange(of: meterKey, initial: true) { _, _ in
            measure()
        }
    }

    /// The scroll target of the problem row.
    nonisolated static let problemRow = "problem"

    // MARK: - Sections

    @ViewBuilder private func sections(_ persona: Binding<Persona>) -> some View {
        Section("Persona") {
            TextField("Label", text: persona.label)
            TextField("Name on the card (optional)", text: optionalText(persona.displayName))
                .textContentType(.name)
        }
        Section("Colour") {
            colours(persona)
        }
        Section {
            Toggle("Alias", isOn: aliasBinding(persona))
            if persona.wrappedValue.isAlias {
                DisclosureButton("Alias Details") {
                    showingAliasDetails = true
                }
            }
        } footer: {
            Text("An alias carries a name and details of its own; nothing from your profile goes on its card.")
        }
        if !persona.wrappedValue.isAlias {
            Section {
                if let label = PersonaEditorView.companyToggleLabel(company: model.profile.company,
                                                                    title: model.profile.title) {
                    Toggle(label, isOn: persona.includeCompany)
                }
                if model.profile.photo != nil {
                    Toggle("Photo, in file and link shares", isOn: persona.includePhoto)
                }
                ForEach(availableChannels, id: \.self) { key in
                    Toggle(Links.label(for: key), isOn: channelBinding(persona, key))
                }
                ForEach(model.profile.custom, id: \.label) { field in
                    Toggle(field.label, isOn: customBinding(persona, field.label))
                }
            } header: {
                Text("From your profile")
            } footer: {
                if let pronouns = model.profile.pronouns {
                    Text("Your pronouns, \(pronouns), go with your name on this card.")
                }
            }
        }
        Section {
            Picker("First", selection: lockBinding(persona, slot: 0)) {
                lockOptions(persona)
            }
            Picker("Second", selection: lockBinding(persona, slot: 1)) {
                lockOptions(persona)
            }
        } header: {
            Text("Lock Screen channels")
        } footer: {
            Text("Your name is always on the Lock Screen card. Channels that do not fit are dropped, last first.")
        }
        Section("Size") {
            meter(form: .fullQR, title: "Full card")
            meter(form: .lockScreen, title: "Lock Screen")
        }
    }

    /// The palette in a wrapping grid: each swatch a 44 pt target named
    /// for VoiceOver, the chosen one ringed in ink.
    private func colours(_ persona: Binding<Persona>) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: PersonaEditorView.swatchTarget), spacing: 4)],
                  alignment: .leading, spacing: 4) {
            ForEach(0..<Palette.colors.count, id: \.self) { index in
                let selected = persona.wrappedValue.color == UInt8(index)
                Button {
                    persona.wrappedValue.color = UInt8(index)
                } label: {
                    Circle()
                        .fill(Theme.personaColor(UInt8(index)))
                        .frame(width: PersonaEditorView.swatchDiameter, height: PersonaEditorView.swatchDiameter)
                        .overlay {
                            Circle()
                                .strokeBorder(Theme.ink, lineWidth: selected ? 2 : 0)
                        }
                        .frame(width: PersonaEditorView.swatchTarget, height: PersonaEditorView.swatchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(PersonaEditorView.swatchLabel(index))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }

    /// The company toggle carries the title too, as `CardBuilder` does: a
    /// title is a role at the company. Nil when the profile has neither.
    nonisolated static func companyToggleLabel(company: String?, title: String?) -> String? {
        switch (company != nil, title != nil) {
        case (true, true): return String(localized: "Company and title")
        case (true, false): return String(localized: "Company")
        case (false, true): return String(localized: "Title")
        case (false, false): return nil
        }
    }

    /// The VoiceOver name of a swatch: the palette colour's name.
    nonisolated static func swatchLabel(_ index: Int) -> String {
        Palette.color(at: UInt8(clamping: index)).name
    }

    @ViewBuilder private func lockOptions(_ persona: Binding<Persona>) -> some View {
        Text("None").tag(nil as FieldKey?)
        ForEach(lockCandidates(persona.wrappedValue), id: \.self) { key in
            Text(Links.label(for: key)).tag(key as FieldKey?)
        }
    }

    @ViewBuilder private func meter(form: CardForm, title: LocalizedStringKey) -> some View {
        HStack {
            Text(title)
            Spacer()
            if let budget = meters[form]?.budget {
                ByteMeter(budget: budget, form: form, compact: true)
            } else if meters[form] != nil {
                Text(form == .lockScreen ? LocalizedStringKey("too big for the Lock Screen") : LocalizedStringKey("cannot build"))
                    .font(Theme.mono)
                    .foregroundStyle(Theme.danger)
            }
        }
    }

    // MARK: - Meters

    /// What the meters depend on; nil until the draft is loaded.
    private var meterKey: BudgetKey? {
        draft.map { model.budgetKey(for: $0) }
    }

    private func measure() {
        guard let draft else {
            meters = [:]
            return
        }
        meters = [.fullQR: model.measure(draft, form: .fullQR), .lockScreen: model.measure(draft, form: .lockScreen)]
    }

    // MARK: - Choices

    /// Profile channels that have a value.
    private var availableChannels: [FieldKey] {
        FieldKey.channels.filter { model.profile.presentChannels.contains($0) }
    }

    /// Channels the compact card may carry: what the persona shares.
    private func lockCandidates(_ persona: Persona) -> [FieldKey] {
        let present = persona.aliasProfile?.presentChannels ?? persona.channels.intersection(model.profile.presentChannels)
        return FieldKey.channels.filter { present.contains($0) }
    }

    // MARK: - Bindings

    private func optionalText(_ base: Binding<String?>) -> Binding<String> {
        Binding(
            get: { base.wrappedValue ?? "" },
            set: { base.wrappedValue = $0.isEmpty ? nil : $0 })
    }

    /// Turning the toggle off keeps the alias profile aside rather than
    /// discarding it, so a tap taken to see what it does is not destructive.
    /// Saving with the toggle off still drops it: the persona is not an alias.
    private func aliasBinding(_ persona: Binding<Persona>) -> Binding<Bool> {
        Binding(
            get: { persona.wrappedValue.isAlias },
            set: { on in
                if !on {
                    stashedAlias = persona.wrappedValue.aliasProfile
                }
                persona.wrappedValue.aliasProfile = PersonaEditorView.alias(
                    turningOn: on, current: persona.wrappedValue.aliasProfile, stashed: stashedAlias)
                persona.wrappedValue.lockScreenChannels = []
            })
    }

    /// The alias profile after the toggle moves: what is already there, else
    /// what was put aside when it was last turned off, else a fresh one.
    nonisolated static func alias(turningOn on: Bool, current: Profile?, stashed: Profile?) -> Profile? {
        guard on else { return nil }
        return current ?? stashed ?? Profile()
    }

    private func channelBinding(_ persona: Binding<Persona>, _ key: FieldKey) -> Binding<Bool> {
        Binding(
            get: { persona.wrappedValue.channels.contains(key) },
            set: { on in
                if on {
                    persona.wrappedValue.channels.insert(key)
                } else {
                    persona.wrappedValue.channels.remove(key)
                    persona.wrappedValue.lockScreenChannels.removeAll { $0 == key }
                }
            })
    }

    private func customBinding(_ persona: Binding<Persona>, _ label: String) -> Binding<Bool> {
        Binding(
            get: { persona.wrappedValue.customLabels.contains(label) },
            set: { on in
                if on {
                    persona.wrappedValue.customLabels.insert(label)
                } else {
                    persona.wrappedValue.customLabels.remove(label)
                }
            })
    }

    /// Slot 0 or 1 of `lockScreenChannels`; choosing the same channel
    /// twice keeps it once.
    private func lockBinding(_ persona: Binding<Persona>, slot: Int) -> Binding<FieldKey?> {
        Binding(
            get: {
                let channels = persona.wrappedValue.lockScreenChannels
                return channels.count > slot ? channels[slot] : nil
            },
            set: { value in
                var slots: [FieldKey?] = [nil, nil]
                let current = persona.wrappedValue.lockScreenChannels
                for (index, key) in current.prefix(2).enumerated() {
                    slots[index] = key
                }
                slots[slot] = value
                var next: [FieldKey] = []
                for key in slots {
                    if let key, !next.contains(key) {
                        next.append(key)
                    }
                }
                persona.wrappedValue.lockScreenChannels = next
            })
    }

    // MARK: - Done

    /// The persona this draft commits to, or why it cannot. Pure, so both the
    /// Done button and leaving the screen judge it the same way.
    nonisolated enum Committed: Equatable {
        case ready(Persona)
        case refused(String)
    }

    nonisolated static func committed(_ draft: Persona) -> Committed {
        let label = draft.label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else {
            return .refused(String(localized: "Give the persona a label."))
        }
        if let displayName = draft.displayName, !FieldValidator.name(displayName, limits: .file).isAccepted {
            return .refused(String(localized: "The name on the card is too long, or has characters a card cannot carry."))
        }
        if draft.isAlias, (draft.aliasProfile?.name ?? "").isEmpty {
            return .refused(String(localized: "An alias needs a name: open Alias Details."))
        }
        var committed = draft
        committed.label = label
        return .ready(committed)
    }

    private func save() {
        guard let draft else {
            dismiss()
            return
        }
        switch PersonaEditorView.committed(draft) {
        case .refused(let reason):
            problem = reason
            refusals += 1
        case .ready(let committed):
            saving = true
            problem = nil
            Task {
                do {
                    try await model.update(committed)
                    saved = true
                    dismiss()
                } catch {
                    problem = AppError(error).message
                    refusals += 1
                }
                saving = false
            }
        }
    }

    /// This screen is pushed, so the Back chevron leaves it, and it used to
    /// take everything with it: a renamed persona, a new colour, three
    /// toggles, gone with no word. Its sibling, the person screen, has always
    /// saved on the way out. Leaving saves what is valid and says what is not,
    /// rather than discarding either in silence.
    private func commitOnLeaving() {
        guard let draft, let original else { return }
        switch PersonaEditorView.leaving(draft: draft, original: original, saved: saved, saving: saving,
                                         coveredByAliasEditor: showingAliasDetails) {
        case .stay:
            return
        case .save(let committed):
            // The screen is going, so the failure goes where every other
            // screen's does: the app's alert.
            Task {
                do {
                    try await model.update(committed)
                } catch {
                    model.error = AppError(error)
                }
            }
        case .refuse(let reason):
            model.error = .refused(String(localized: "\(reason) Your changes to this persona were not saved."))
        }
    }

    /// What leaving the screen does with the draft.
    nonisolated enum Leaving: Equatable {
        /// Nothing to write: no change, or Done already saved it.
        case stay
        case save(Persona)
        case refuse(String)
    }

    /// Only a real departure judges the draft. Pushing the alias editor is
    /// not one: the screen disappears under it and comes back.
    nonisolated static func leaving(draft: Persona, original: Persona, saved: Bool, saving: Bool,
                                    coveredByAliasEditor: Bool) -> Leaving {
        guard !coveredByAliasEditor, !saved, !saving, draft != original else { return .stay }
        switch committed(draft) {
        case .ready(let persona): return .save(persona)
        case .refused(let reason): return .refuse(reason)
        }
    }
}
