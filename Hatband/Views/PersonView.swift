import HatbandCore
import SwiftUI

/// One person: links with their domains, keys in mono, verification and
/// key fetches labelled with the host they touch, meetings, tags, Add to
/// Contacts, and Forget. The sections are in `PersonSections.swift`; this
/// file holds the editable copy and every action.
@MainActor struct PersonView: View {
    let personID: String
    @Environment(AppModel.self) private var model

    init(personID: String) {
        self.personID = personID
    }

    var body: some View {
        if let person = model.people.first(where: { $0.id == personID }) {
            PersonDetail(person: person)
                .id(person.id)
        } else {
            ContentUnavailableView("Forgotten", systemImage: "person.slash",
                                   description: Text("This person is no longer on your phone."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.ground)
        }
    }

    /// Edits are committed as the scene leaves the foreground: at
    /// `.inactive`, which comes before `.background` and the lock that
    /// empties `people`, and again at `.background` for good measure.
    nonisolated static func commitsEdits(entering phase: ScenePhase) -> Bool {
        phase != .active
    }

    /// Whether a fetch that has just come back may be shown and stored: only
    /// while unlocked and while the person is still on the phone. A lock or
    /// a Forget during the fetch drops the answer.
    nonisolated static func keepsFetchResult(locked: Bool, people: [Person], personID: String) -> Bool {
        !locked && people.contains { $0.id == personID }
    }

    /// What one button's fetch said. Keyed on the button, which is one per
    /// kind on this screen: tapping it again replaces its line rather than
    /// adding a second, and two identical answers no longer share an id.
    nonisolated struct FetchResult: Identifiable, Equatable {
        let id: FetchTarget.Kind
        var text: String
    }

    /// `results` with `text` as the answer for `kind`, in place when that
    /// button has answered before, else at the end.
    nonisolated static func recording(_ text: String, for kind: FetchTarget.Kind,
                                      in results: [FetchResult]) -> [FetchResult] {
        var next = results
        if let index = next.firstIndex(where: { $0.id == kind }) {
            next[index].text = text
        } else {
            next.append(FetchResult(id: kind, text: text))
        }
        return next
    }

    /// "Forget Leopold Bloom?", or without a name, "Forget this person?".
    nonisolated static func forgetTitle(_ name: String?) -> String {
        guard let name else { return String(localized: "Forget this person?") }
        return String(localized: "Forget \(name)?")
    }

    /// A fetch that failed, as a sentence that names the host.
    nonisolated static func describe(_ error: any Error, host: String) -> String {
        if let fetch = error as? ExplicitFetch.Error {
            switch fetch {
            case .notHTTPS: return String(localized: "\(host) is not an https address.")
            case .noResponse: return String(localized: "No response from \(host).")
            // A status is a code, not a quantity: no grouping separator.
            case .status(let code): return String(localized: "\(host) answered \(String(code)).")
            case .tooLarge: return String(localized: "The answer from \(host) was too large.")
            }
        }
        return String(localized: "\(host) could not be reached.")
    }

    /// The key fetches answer in the Keys section; the rest under Verify.
    nonisolated static let keyFetchKinds: Set<FetchTarget.Kind> = [.wkdAdvanced, .wkdDirect, .keysOpenPGP]

    /// What a fetch's answer says about `card`, and the certificate to keep
    /// when it is one that hashes to the card's fingerprint.
    nonisolated static func fetchOutcome(_ target: FetchTarget, data: Data,
                                         card: Card) -> (message: String, key: [UInt8]?) {
        let text = String(decoding: data, as: UTF8.self)
        switch target {
        case .wkdAdvanced, .wkdDirect, .keysOpenPGP:
            let bytes = text.contains("-----BEGIN PGP") ? OpenPGP.dearmor(text) : Array(data)
            guard let bytes, let fingerprint = card.gpgFingerprint else {
                return (String(localized: "\(target.host) did not return a key."), nil)
            }
            guard Verify.certificate(bytes, matches: fingerprint) else {
                return (String(localized: "\(target.host) returned a key with a different fingerprint."), nil)
            }
            return (String(localized: "Key fetched from \(target.host) and kept."), bytes)
        case .githubKeys:
            guard let ssh = card.ssh, Verify.githubKeys(text, matches: ssh) else {
                return (String(localized: "github.com does not list this SSH key."), nil)
            }
            return (String(localized: "github.com lists this SSH key."), nil)
        case .githubGPG:
            guard let bytes = OpenPGP.dearmor(text), let fingerprint = card.gpgFingerprint else {
                return (String(localized: "github.com did not return a key."), nil)
            }
            guard Verify.certificate(bytes, matches: fingerprint) else {
                return (String(localized: "github.com serves a key with a different fingerprint."), nil)
            }
            return (String(localized: "github.com serves a key with this fingerprint."), bytes)
        case .mastodonLookup:
            guard let website = card.website,
                  Verify.mastodonVerified(json: data, website: CanonicalURI.website(website.address,
                                                                                    insecure: website.insecure))
            else {
                return (String(localized: "\(target.host) has not verified the website."), nil)
            }
            return (String(localized: "\(target.host) verified the website link."), nil)
        }
    }
}

/// Holds the editable copy; commits on submit, on leaving, when the scene
/// leaves the foreground, and on every action that is not typing.
@MainActor private struct PersonDetail: View {
    let person: Person
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    /// The person as this screen last saw them, and the copy it edits. The
    /// difference between the two is what a commit writes, through
    /// `PersonEdits`; whenever the model's copy changes, both move onto it
    /// with the pending edits carried across.
    @State private var base: Person
    @State private var edited: Person
    @State private var newTag = ""
    @State private var busy: FetchTarget.Kind?
    @State private var results: [PersonView.FetchResult] = []
    @State private var showingContact = false
    @State private var confirmingForget = false
    /// Held until confirmed. The person has a dialog and ten seconds of undo;
    /// a meeting had neither, and it carries the place and note you typed.
    @State private var pendingMeetingDelete: IndexSet?

    init(person: Person) {
        self.person = person
        _base = State(initialValue: person)
        _edited = State(initialValue: person)
    }

    private var card: Card { person.card }

    var body: some View {
        List {
            PersonHeaderSection(person: person)
            PersonLinksSection(card: card)
            PersonKeysSection(person: person, busy: busy, results: results, fetch: fetch)
            if PersonVerifySection.applies(to: card) {
                PersonVerifySection(card: card, busy: busy, results: results, fetch: fetch)
            }
            PersonMeetingsSection(encounters: $edited.encounters, commit: commit) { pendingMeetingDelete = $0 }
            PersonNotesSection(note: $edited.note, tags: $edited.tags, newTag: $newTag, commit: commit)
            PersonFollowUpSection(followUp: $edited.followUp, commit: commit)
            PersonContactsSection(person: person) { showingContact = true }
            Section {
                Button("Forget", role: .destructive) {
                    confirmingForget = true
                }
            }
        }
        .grounded()
        .navigationTitle(card.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            commit()
        }
        .onChange(of: scenePhase) { _, phase in
            if PersonView.commitsEdits(entering: phase) {
                commit()
            }
        }
        .onChange(of: person) { _, current in
            edited = PersonEdits.apply(from: base, to: edited, onto: current)
            base = current
        }
        .sheet(isPresented: $showingContact) {
            UnknownContactView(person: person, met: person.encounters.first?.date)
                .privacyCovered()
        }
        .confirmationDialog("Delete this meeting?", isPresented: meetingDeletePresented, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let pendingMeetingDelete {
                    edited.encounters.remove(atOffsets: pendingMeetingDelete)
                    commit()
                }
                pendingMeetingDelete = nil
            }
            Button("Keep", role: .cancel) { pendingMeetingDelete = nil }
        } message: {
            Text("The day, the place and the note go with it. There is no undo for a meeting.")
        }
        .confirmationDialog(PersonView.forgetTitle(card.name), isPresented: $confirmingForget, titleVisibility: .visible) {
            Button("Forget", role: .destructive) {
                forget()
            }
        } message: {
            Text("The card and every meeting go. You have ten seconds to undo.")
        }
    }

    // MARK: - Actions

    /// The answer is dropped, unshown and unstored, when a lock or a
    /// Forget happened while it was out.
    private func fetch(_ target: FetchTarget) {
        busy = target.kind
        Task {
            do {
                let data = try await ExplicitFetch.get(target)
                if PersonView.keepsFetchResult(locked: model.locked, people: model.people, personID: person.id) {
                    let outcome = PersonView.fetchOutcome(target, data: data, card: card)
                    if let key = outcome.key {
                        store(key)
                    }
                    report(outcome.message, for: target.kind)
                }
            } catch {
                report(PersonView.describe(error, host: target.host), for: target.kind)
            }
            busy = nil
        }
    }

    /// Shown under its button and read out: the answer arrives seconds
    /// after the tap, when VoiceOver focus has moved on.
    private func report(_ text: String, for kind: FetchTarget.Kind) {
        results = PersonView.recording(text, for: kind, in: results)
        AccessibilityNotification.Announcement(text).post()
    }

    /// Only onto the person as they are now: still on the phone, still
    /// without a key.
    private func store(_ bytes: [UInt8]) {
        guard !model.locked, let current = model.people.first(where: { $0.id == person.id }), current.gpgKey == nil else {
            return
        }
        do {
            try model.storeVerifiedGPGKey(bytes, for: current)
        } catch {
            model.error = AppError(error)
        }
    }

    private var meetingDeletePresented: Binding<Bool> {
        Binding(get: { pendingMeetingDelete != nil }, set: { if !$0 { pendingMeetingDelete = nil } })
    }

    private func commit() {
        guard let current = model.people.first(where: { $0.id == person.id }) else { return }
        let candidate = PersonEdits.apply(from: base, to: edited, onto: current)
        guard candidate != current else { return }
        do {
            try model.update(candidate)
        } catch {
            model.error = AppError(error)
        }
    }

    private func forget() {
        do {
            try model.forget(person)
            model.route.person = nil
        } catch {
            model.error = AppError(error)
        }
    }
}
