import HatbandCore
import SwiftUI
import UIKit

// The person screen's sections, in the order `PersonView` shows them. Each
// reads what it is given; edits and fetches go back through bindings and
// closures to `PersonDetail`, which holds the copy and commits it.

/// Photo, name, company, how the person reached this phone, the card's day.
@MainActor struct PersonHeaderSection: View {
    let person: Person
    /// Grows with the text beside it.
    @ScaledMetric(relativeTo: .title2) private var photoSide: CGFloat = 64

    private var card: Card { person.card }

    var body: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                if let photo = person.currentPhoto, let image = UIImage(data: Data(photo)) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: photoSide, height: photoSide)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(card.displayName)
                            .font(.title2.bold())
                        if card.flags.contains(.alias) {
                            Image(systemName: Theme.flower)
                                .foregroundStyle(Theme.tertiary)
                                .accessibilityLabel("Alias")
                        }
                    }
                    PersonRoleLines(card: card)
                    if let company = card.company {
                        Text(company)
                            .foregroundStyle(.secondary)
                    }
                    Text(trustText)
                        .font(Theme.mono)
                        .foregroundStyle(trustColor)
                    // A card nobody signed was never issued: its day is the day it was read.
                    if person.trust != .unverified {
                        Text("Card issued \(DayText.issued(card.issuedDay))")
                            .font(Theme.mono)
                            .foregroundStyle(Theme.tertiary)
                    }
                }
            }
            .listRowBackground(
                HStack(spacing: 0) {
                    Rectangle()
                        .fill(Theme.personaColor(card.color))
                        .frame(width: 4)
                    Color.clear
                }
            )
        }
    }

    private var trustText: String {
        switch person.trust {
        case .inPerson:
            return String(localized: "Met in person, \(DayText.abbreviated(person.createdAt))")
        case .byFile:
            return String(localized: "Received as a file or link, \(DayText.abbreviated(person.createdAt))")
        case .keyChanged:
            return String(localized: "Key changed and accepted by you")
        case .unverified:
            return person.source.notSignedText ?? String(localized: "Not signed")
        }
    }

    /// A changed key in red; a card nobody signed in the warning colour.
    private var trustColor: Color {
        switch person.trust {
        case .keyChanged: Theme.danger
        case .unverified: Theme.warning
        case .inPerson, .byFile: Theme.tertiary
        }
    }
}

/// Pronouns and title, under the name in the header, when the card has
/// them.
@MainActor struct PersonRoleLines: View {
    let card: Card

    var body: some View {
        if let pronouns = card.pronouns {
            Text(pronouns)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text("Pronouns: \(pronouns)"))
        }
        if let title = card.title {
            Text(title)
                .accessibilityLabel(Text("Title: \(title)"))
        }
    }
}

/// Every channel on the card, with its domain and a copy button.
@MainActor struct PersonLinksSection: View {
    let card: Card

    var body: some View {
        Section("Links") {
            let rows = Links.rows(for: card)
            if rows.isEmpty {
                Text("No contact details on this card.")
                    .foregroundStyle(.secondary)
            }
            ForEach(rows) { row in
                linkRow(row)
            }
        }
    }

    private func linkRow(_ row: Links.Row) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let url = row.url, let destination = URL(string: url) {
                    Link(destination: destination) {
                        Text(row.text)
                            .font(row.mono ? Theme.mono : .body)
                            .underline()
                            .multilineTextAlignment(.leading)
                    }
                } else {
                    Text(row.text)
                        .font(row.mono ? Theme.mono : .body)
                }
                if let domain = row.domain {
                    Text(domain)
                        .font(Theme.mono)
                        .foregroundStyle(Theme.tertiary)
                }
            }
            Spacer()
            CopyButton(text: row.text, label: String(localized: "Copy \(row.label)", comment: "Copies a field; the label names it"))
        }
        .buttonStyle(.borderless)
    }
}

/// The card's key, a previous one after an accepted change, SSH lines to
/// copy, and the GPG key on file or the buttons that fetch it.
@MainActor struct PersonKeysSection: View {
    let person: Person
    let busy: FetchTarget.Kind?
    let results: [PersonView.FetchResult]
    let fetch: (FetchTarget) -> Void

    private var card: Card { person.card }

    var body: some View {
        Section("Keys") {
            if let key = person.publicKey, let fingerprint = KeyFingerprint(publicKey: key) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Card key fingerprint")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    FingerprintText(bytes: fingerprint.full)
                }
            } else if let short = person.keyFingerprint {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Lock Screen key fingerprint")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    FingerprintText(bytes: short)
                }
            } else {
                Text("No key on this card.")
                    .foregroundStyle(.secondary)
            }
            if case .keyChanged(let previous) = person.trust, !previous.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Previous key")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    FingerprintText(bytes: PersonKeysSection.fingerprintBytes(previous))
                }
            }
            if let ssh = card.ssh, let kind = SSHPublicKey.Kind(rawValue: ssh.kind), kind != .rsa,
               let key = try? SSHPublicKey(kind: kind, inlineBytes: ssh.bytes) {
                CopyButton(text: key.authorizedKeysLine(), label: String(localized: "Copy authorized_keys Line"),
                           title: String(localized: "Copy authorized_keys Line"))
                if let email = card.email {
                    CopyButton(text: key.allowedSignersLine(principal: email),
                               label: String(localized: "Copy allowed_signers Line"),
                               title: String(localized: "Copy allowed_signers Line"))
                }
            }
            if let gpgKey = person.gpgKey {
                Label("GPG key on file, \(Int64(gpgKey.count).formatted(.byteCount(style: .file)))", systemImage: "key")
                    .foregroundStyle(.secondary)
            } else if let fingerprint = card.gpgFingerprint {
                if let email = card.email, let at = email.lastIndex(of: "@") {
                    let local = String(email[..<at])
                    let domain = String(email[email.index(after: at)...])
                    FetchButton(target: .wkdAdvanced(local: local, domain: domain), busy: busy, fetch: fetch)
                    FetchButton(target: .wkdDirect(local: local, domain: domain), busy: busy, fetch: fetch)
                }
                FetchButton(target: .keysOpenPGP(fingerprint: fingerprint), busy: busy, fetch: fetch)
            }
            FetchResultRows(results: results, keys: true)
        }
    }

    /// A stored pin is a 32-byte key or an 8-byte fingerprint.
    nonisolated private static func fingerprintBytes(_ previous: [UInt8]) -> [UInt8] {
        if let fingerprint = KeyFingerprint(publicKey: previous) {
            return fingerprint.full
        }
        return previous
    }
}

/// Checks of the card's claims against the services it names.
@MainActor struct PersonVerifySection: View {
    let card: Card
    let busy: FetchTarget.Kind?
    let results: [PersonView.FetchResult]
    let fetch: (FetchTarget) -> Void

    /// Whether the card names anything there is a check for.
    static func applies(to card: Card) -> Bool {
        (card.github != nil && (card.ssh != nil || card.gpgFingerprint != nil))
            || (card.mastodon != nil && card.website != nil)
    }

    var body: some View {
        Section("Verify") {
            if let user = card.github, card.ssh != nil {
                FetchButton(target: .githubKeys(user: user), busy: busy, fetch: fetch)
            }
            if let user = card.github, card.gpgFingerprint != nil {
                FetchButton(target: .githubGPG(user: user), busy: busy, fetch: fetch)
            }
            if let handle = card.mastodon, let parts = PersonVerifySection.mastodonParts(handle), card.website != nil {
                FetchButton(target: .mastodonLookup(user: parts.user, instance: parts.instance), busy: busy,
                            fetch: fetch)
            }
            FetchResultRows(results: results, keys: false)
        }
    }

    /// `user@instance`, a leading `@` tolerated, split at the last `@`.
    nonisolated static func mastodonParts(_ handle: String) -> (user: String, instance: String)? {
        let text = handle.hasPrefix("@") ? String(handle.dropFirst()) : handle
        guard let at = text.lastIndex(of: "@"), at != text.startIndex, text.index(after: at) != text.endIndex else {
            return nil
        }
        return (String(text[..<at]), String(text[text.index(after: at)...]))
    }
}

/// One fetch, named for the host it touches, with a spinner while it is
/// out. Every fetch button waits while any one is out.
@MainActor struct FetchButton: View {
    let target: FetchTarget
    let busy: FetchTarget.Kind?
    let fetch: (FetchTarget) -> Void

    var body: some View {
        Button {
            fetch(target)
        } label: {
            HStack {
                Label(target.buttonTitle, systemImage: "network")
                if busy == target.kind {
                    Spacer()
                    ProgressView()
                }
            }
        }
        .disabled(busy != nil)
    }
}

/// The answers of the key fetches, or of the checks.
@MainActor struct FetchResultRows: View {
    let results: [PersonView.FetchResult]
    let keys: Bool

    var body: some View {
        ForEach(results.filter { PersonView.keyFetchKinds.contains($0.id) == keys }) { result in
            Text(result.text)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

/// Each meeting's day and rough place, with the place name and note to edit.
@MainActor struct PersonMeetingsSection: View {
    @Binding var encounters: [Encounter]
    let commit: () -> Void
    /// Asks first; a meeting has no undo.
    let delete: (IndexSet) -> Void

    var body: some View {
        Section("Meetings") {
            ForEach($encounters) { $encounter in
                VStack(alignment: .leading, spacing: 4) {
                    Text(encounter.date.formatted(date: .abbreviated, time: .shortened))
                    .font(Theme.mono)
                    .foregroundStyle(Theme.tertiary)
                    TextField("Where", text: $encounter.label)
                        .onSubmit {
                            commit()
                        }
                    TextField("Note", text: $encounter.note)
                        .onSubmit {
                            commit()
                        }
                    Group {
                        if let fix = encounter.fix {
                            Text("Near \(ReviewSheet.coordinateText(fix))")
                        } else {
                            Text("No location")
                        }
                    }
                        .font(Theme.mono)
                        .foregroundStyle(Theme.tertiary)
                }
            }
            .onDelete(perform: delete)
        }
    }
}

/// The person's note and tags.
@MainActor struct PersonNotesSection: View {
    @Binding var note: String
    @Binding var tags: [String]
    @Binding var newTag: String
    let commit: () -> Void

    var body: some View {
        Section("Notes and tags") {
            TextField("Note", text: $note, axis: .vertical)
                .onSubmit {
                    commit()
                }
            TagEditor(tags: $tags, text: $newTag, onChange: commit)
        }
    }
}

/// A day to follow up, set and cleared here and found again under People's
/// Due filter. Hatband sends no reminder: nothing outside the app knows.
@MainActor struct PersonFollowUpSection: View {
    @Binding var followUp: Date?
    let commit: () -> Void

    var body: some View {
        Section {
            if let day = followUp {
                DatePicker("Follow up on", selection: dayBinding(day), displayedComponents: .date)
                Button("Clear Follow-Up", role: .destructive) {
                    followUp = nil
                    commit()
                    AccessibilityNotification.Announcement(String(localized: "Follow-up cleared")).post()
                }
            } else {
                Button {
                    let day = PersonFollowUpSection.day(PersonFollowUpSection.tomorrow(after: Date()))
                    followUp = day
                    commit()
                    AccessibilityNotification.Announcement(
                        String(localized: "Follow-up set for \(day.formatted(date: .complete, time: .omitted))")).post()
                } label: {
                    Label("Set a Follow-Up Date", systemImage: "clock")
                }
            }
        } header: {
            Text("Follow-up")
        } footer: {
            Text("Shown in People under Due from that day on. Hatband sends no reminder.")
        }
    }

    /// The picker moves the day; the stored value stays its start.
    private func dayBinding(_ current: Date) -> Binding<Date> {
        Binding(
            get: { followUp ?? current },
            set: { picked in
                followUp = PersonFollowUpSection.day(picked)
                commit()
            })
    }

    /// The start of `date`'s day in whole seconds, the form the codec keeps.
    nonisolated static func day(_ date: Date, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: date)
        return Date(timeIntervalSince1970: start.timeIntervalSince1970.rounded(.down))
    }

    nonisolated static func tomorrow(after date: Date, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date
    }
}

/// Add to Contacts and the vCard share, and what each one sends.
@MainActor struct PersonContactsSection: View {
    let person: Person
    let addToContacts: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            Button(action: addToContacts) {
                Label("Add to Contacts", systemImage: "person.crop.circle.badge.plus")
            }
            ShareLink(item: vcardFile, preview: SharePreview(person.card.displayName)) {
                Label("Share as vCard", systemImage: "square.and.arrow.up")
            }
        } footer: {
            Text("Both send the name, company, numbers, addresses and links. The vCard also carries the day you met, your note and any key. Neither sends where you were.")
        }
    }

    /// The note says the day you met and nothing else, as the footer
    /// above promises: never the place.
    private var vcardFile: VCardFile {
        let met = person.encounters.first.map { Links.metNote(for: $0) }
        let text = model.vcard(for: person, met: met).text
        return VCardFile(bytes: Array(text.utf8), name: CardView.fileBase(person.card.name ?? "") + ".vcf")
    }
}
