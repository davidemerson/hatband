import Foundation
import HatbandCore

/// A card that is not Hatband's, as the review edits it: what a vCard or
/// MECARD QR said (`ForeignContact`), or what text recognition guessed off
/// a paper card (`PaperCardGuess`). Every field is text the reader can
/// change; `card(personaID:issuedDay:limits:)` turns it into the unsigned
/// HB1 card that is stored, normalising each value and judging it with the
/// same `FieldValidator` a scanned Hatband card goes through. Nothing in it
/// is signed or verified, and the person it makes is `.unverified`.
nonisolated struct ForeignDraft: Equatable, Sendable {
    /// A field of the draft. The `other` cases are the second and later
    /// phones, emails and websites, which the card carries as custom fields.
    nonisolated enum Key: Hashable, Sendable {
        case name, pronouns, title, company, phone, email, website, note
        case otherPhone(Int), otherEmail(Int), otherWebsite(Int)
    }

    /// What the review says under a field: why it will be left out, or what
    /// looks off about a value that will be kept.
    nonisolated enum Message: Equatable, Sendable {
        case problem(String)
        case warning(String)
    }

    var name = ""
    var pronouns = ""
    var title = ""
    var company = ""
    var phone = ""
    var email = ""
    var website = ""
    var otherPhones: [String] = []
    var otherEmails: [String] = []
    var otherWebsites: [String] = []
    var note = ""
    /// Other readings of a field, best first, for a paper card's name, title
    /// and company. Picking one replaces the field's text.
    var alternatives: [Key: [String]] = [:]
    /// "Label: reason" for each value that was read but is not shown at all:
    /// it hides characters (a bidi override, a zero-width joiner) that an
    /// editable field would carry along unseen.
    var withheld: [String] = []

    init() {}

    // MARK: - Reading

    /// The contact a QR code carried. The first phone, email and URL take
    /// the card's own fields; the rest follow as others.
    init(contact: ForeignContact) {
        name = keep(contact.name, String(localized: "Name"))
        pronouns = keep(contact.pronouns, String(localized: "Pronouns"))
        title = keep(contact.title, String(localized: "Title"))
        company = keep(contact.organization, String(localized: "Company"))
        var phones: [String] = []
        for value in contact.phones {
            if let kept = keepOrNil(value, String(localized: "Phone")) { phones.append(kept) }
        }
        var emails: [String] = []
        for value in contact.emails {
            if let kept = keepOrNil(value, String(localized: "Email")) { emails.append(kept) }
        }
        var urls: [String] = []
        for value in contact.urls {
            if let kept = keepOrNil(value, String(localized: "Website")) { urls.append(kept) }
        }
        phone = phones.first ?? ""
        otherPhones = Array(phones.dropFirst())
        email = emails.first ?? ""
        otherEmails = Array(emails.dropFirst())
        website = urls.first ?? ""
        otherWebsites = Array(urls.dropFirst())
        note = keep(contact.note, String(localized: "Note"), allowNewlines: true)
    }

    /// The guess at a paper card: its best candidate in each field, every
    /// phone, email and URL it found, and the runner-up names, titles and
    /// companies as alternatives.
    init(guess: PaperCardGuess) {
        self.init(contact: guess.contact)
        for (key, candidates) in [(Key.name, guess.names), (.title, guess.titles), (.company, guess.companies)] {
            let chosen = text(for: key)
            var seen = Set([chosen])
            let others = candidates.map(\.value).filter { value in
                ForeignDraft.hiddenProblem(in: value) == nil && seen.insert(value).inserted
            }
            if !others.isEmpty {
                alternatives[key] = Array(others.prefix(5))
            }
        }
    }

    /// The text of a single-valued field.
    func text(for key: Key) -> String {
        switch key {
        case .name: name
        case .pronouns: pronouns
        case .title: title
        case .company: company
        case .phone: phone
        case .email: email
        case .website: website
        case .note: note
        case .otherPhone(let index): otherPhones.indices.contains(index) ? otherPhones[index] : ""
        case .otherEmail(let index): otherEmails.indices.contains(index) ? otherEmails[index] : ""
        case .otherWebsite(let index): otherWebsites.indices.contains(index) ? otherWebsites[index] : ""
        }
    }

    // MARK: - Judging

    /// The fields that would be stored and what to say under each field.
    nonisolated struct Judged: Equatable, Sendable {
        var name: String?
        var pronouns: String?
        var title: String?
        var company: String?
        var phone: String?
        var email: String?
        var website: Website?
        var custom: [CustomField] = []
        var messages: [Key: Message] = [:]

        /// Nothing would be stored: Save has nothing to save.
        var isEmpty: Bool {
            name == nil && pronouns == nil && title == nil && company == nil && phone == nil && email == nil
                && website == nil && custom.isEmpty
        }
    }

    /// Each non-blank field normalised (`Normalize`) and then screened
    /// (`FieldValidator`), as the profile editor judges the owner's own
    /// fields. A field that fails either is left out and says why.
    func judged(limits: Limits) -> Judged {
        var out = Judged()
        func apply(_ verdict: Verdict, _ key: Key) -> Bool {
            switch verdict {
            case .ok:
                return true
            case .warning(let text):
                out.messages[key] = .warning(VerdictWords.reason(text))
                return true
            case .reject(let text):
                out.messages[key] = .problem(VerdictWords.reason(text))
                return false
            }
        }
        func text(_ value: String, _ key: Key, check: (String) -> Verdict) -> String? {
            let trimmed = ForeignDraft.trim(value)
            guard !trimmed.isEmpty, apply(check(trimmed), key) else { return nil }
            return trimmed
        }
        func normalised(_ value: String, _ key: Key, _ normalise: (String) throws -> String,
                        check: (String) -> Verdict) -> String? {
            guard !ForeignDraft.trim(value).isEmpty else { return nil }
            do {
                let stored = try normalise(value)
                return apply(check(stored), key) ? stored : nil
            } catch {
                out.messages[key] = .problem(ProfileDraft.describe(error))
                return nil
            }
        }
        func site(_ value: String, _ key: Key) -> Website? {
            guard !ForeignDraft.trim(value).isEmpty else { return nil }
            do {
                let site = try Normalize.website(value)
                guard apply(FieldValidator.website(site.address, limits: limits), key) else { return nil }
                if site.insecure, out.messages[key] == nil {
                    out.messages[key] = .warning(String(localized: "not encrypted"))
                }
                return Website(address: site.address, insecure: site.insecure)
            } catch {
                out.messages[key] = .problem(ProfileDraft.describe(error))
                return nil
            }
        }

        out.name = text(name, .name) { FieldValidator.name($0, limits: limits) }
        out.pronouns = text(pronouns, .pronouns) { FieldValidator.pronouns($0, limits: limits) }
        out.title = text(title, .title) { FieldValidator.title($0, limits: limits) }
        out.company = text(company, .company) { FieldValidator.company($0, limits: limits) }
        out.phone = normalised(phone, .phone, Normalize.phone) { FieldValidator.phone($0, limits: limits) }
        out.email = normalised(email, .email, Normalize.email) { FieldValidator.email($0, limits: limits) }
        out.website = site(website, .website)

        var custom: [(CustomField, Key)] = []
        for (index, value) in otherPhones.enumerated() {
            let key = Key.otherPhone(index)
            if let number = normalised(value, key, Normalize.phone, check: { FieldValidator.customValue($0, kind: .phone, limits: limits) }) {
                custom.append((CustomField(label: String(localized: "Phone \(index + 2)"), value: number, kind: .phone), key))
            }
        }
        for (index, value) in otherEmails.enumerated() {
            let key = Key.otherEmail(index)
            if let address = normalised(value, key, Normalize.email, check: { FieldValidator.customValue($0, kind: .email, limits: limits) }) {
                custom.append((CustomField(label: String(localized: "Email \(index + 2)"), value: address, kind: .email), key))
            }
        }
        for (index, value) in otherWebsites.enumerated() {
            let key = Key.otherWebsite(index)
            if let found = site(value, key) {
                // A custom link is a whole URL; the card's own website field
                // keeps the scheme in a flag instead.
                let url = CanonicalURI.website(found.address, insecure: found.insecure)
                if apply(FieldValidator.customValue(url, kind: .url, limits: limits), key) {
                    custom.append((CustomField(label: String(localized: "Website \(index + 2)"), value: url, kind: .url), key))
                }
            }
        }
        if let text = text(note, .note, check: { FieldValidator.customValue($0, kind: .text, limits: limits) }) {
            custom.append((CustomField(label: String(localized: "Note"), value: text, kind: .text), .note))
        }
        // Past the form's count, the last ones go, and say so.
        let allowed = max(0, limits.customFields)
        for (_, key) in custom.dropFirst(allowed) {
            out.messages[key] = .problem(String(localized: "more than \(allowed) extra fields"))
        }
        out.custom = custom.prefix(allowed).map(\.0)
        return out
    }

    /// The unsigned HB1 card to store: no key, no fingerprint, no signature,
    /// the given random id and day, and only the fields that passed.
    func card(personaID: [UInt8], issuedDay: UInt32, limits: Limits) -> Card {
        let judged = judged(limits: limits)
        var card = Card(personaID: personaID, issuedDay: issuedDay)
        card.name = judged.name
        card.pronouns = judged.pronouns
        card.title = judged.title
        card.company = judged.company
        card.phone = judged.phone
        card.email = judged.email
        card.website = judged.website
        card.custom = judged.custom
        return card
    }

    // MARK: - Private

    static func trim(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The value, or "" when absent or withheld.
    private mutating func keep(_ value: String?, _ label: String, allowNewlines: Bool = false) -> String {
        value.flatMap { keepOrNil($0, label, allowNewlines: allowNewlines) } ?? ""
    }

    /// Nil, and a line in `withheld`, for a value hiding a character no card
    /// text may hold. Only those are withheld: a value that is merely too
    /// long or in the wrong form is shown, with its problem, for the reader
    /// to fix.
    private mutating func keepOrNil(_ value: String, _ label: String, allowNewlines: Bool = false) -> String? {
        if let reason = ForeignDraft.hiddenProblem(in: value, allowNewlines: allowNewlines) {
            withheld.append(String(localized: "\(label): \(reason)", comment: "A field left off the card, and why"))
            return nil
        }
        return value
    }

    /// Why `value` holds a character no card text may (a control, a format
    /// character, a default ignorable), or nil. Length and blankness are
    /// not this check's business.
    static func hiddenProblem(in value: String, allowNewlines: Bool = false) -> String? {
        guard case .reject(let reason) = TextCheck.check(value, maxBytes: .max, allowNewlines: allowNewlines),
              reason != "empty"
        else { return nil }
        return reason
    }
}

/// What a scanned QR code is, before anything is decoded for keeps.
nonisolated enum ScanPayload: Equatable, Sendable {
    /// An HB1 link: the review decodes it again.
    case hatband
    /// A vCard or MECARD.
    case contact(ForeignContact)
    /// Not a card at all, or a contact card that cannot be read: the
    /// sentence the scan sheet shows, and the camera stays up.
    case refused(String)

    static func classify(_ text: String) -> ScanPayload {
        if (try? HB1.decode(url: text)) != nil {
            return .hatband
        }
        do {
            return .contact(try ForeignContact.parse(text))
        } catch let error as ForeignContact.Error {
            return .refused(message(for: error))
        } catch {
            return .refused(notACard)
        }
    }

    static let notACard = String(localized: "That QR code is not a card.")

    /// A plain sentence for each way a contact card is refused.
    static func message(for error: ForeignContact.Error) -> String {
        switch error {
        case .notAContact:
            return notACard
        case .tooLarge:
            return String(localized: "That contact card is too large to read.")
        case .controlCharacter:
            return String(localized: "That contact card holds characters no card may hold, so it was not read.")
        case .unsupportedVersion(let version):
            return String(localized: "That contact card is vCard version \(version), which Hatband cannot read.")
        case .empty:
            return String(localized: "That contact card has nothing in it Hatband can keep.")
        }
    }
}

/// Text recognition's observations, put in reading order for
/// `PaperCardGuess`. Kept apart from Vision so the ordering is testable.
nonisolated enum PaperCardLines {
    /// One recognised line: its text, and its box in the image's normalised
    /// coordinates with the origin at the lower left, as Vision gives them.
    nonisolated struct Observed: Equatable, Sendable {
        var text: String
        var minX: Double
        var minY: Double
        var height: Double
    }

    /// Top to bottom; lines whose boxes share most of their height are one
    /// row, read left to right. The height is passed on, the unit being the
    /// same for every line.
    static func lines(_ observed: [Observed]) -> [PaperCardGuess.Line] {
        let kept = observed.filter {
            !ForeignDraft.trim($0.text).isEmpty && $0.height.isFinite && $0.minY.isFinite && $0.minX.isFinite
        }
        let byTop = kept.sorted { $0.minY + $0.height > $1.minY + $1.height }
        var rows: [[Observed]] = []
        for line in byTop {
            if let first = rows.last?.first,
               (first.minY + first.height) - (line.minY + line.height) <= min(first.height, line.height) / 2 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.flatMap { $0.sorted { $0.minX < $1.minX } }
            .map { PaperCardGuess.Line($0.text, height: $0.height > 0 ? $0.height : nil) }
    }
}

nonisolated extension CardSource {
    /// How the review, the person screen and People name a card that is not
    /// Hatband's; nil for a Hatband card.
    var notSignedText: String? {
        switch self {
        case .vcardQR: String(localized: "Not signed — read from a contact QR code")
        case .paperCard: String(localized: "Not signed — read from a paper card")
        case .scan, .photo, .file, .link: nil
        }
    }
}
