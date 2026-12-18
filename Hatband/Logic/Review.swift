import Foundation
import HatbandCore

/// Where a card came from. Wire values 0 to 5.
nonisolated enum CardSource: UInt8, Sendable {
    case scan, photo, file, link
    /// A vCard or MECARD QR code: someone else's app, nothing signed.
    case vcardQR
    /// Text recognised in a photograph of a paper card.
    case paperCard

    /// Read off a screen or paper in the same room.
    var isInPerson: Bool {
        switch self {
        case .scan, .photo, .vcardQR, .paperCard: true
        case .file, .link: false
        }
    }

    /// Not a Hatband card: stored unsigned, as `Trust.unverified`.
    var isForeign: Bool {
        self == .vcardQR || self == .paperCard
    }

    /// What a QR can carry for a scanned or photographed Hatband card; the
    /// 32 KB form otherwise. A card that is not Hatband's is built on this
    /// phone from what was read, so no QR form constrains it: a contact's
    /// note runs past the QR form's 128 bytes.
    var limits: Limits {
        switch self {
        case .scan, .photo: .qr
        case .file, .link, .vcardQR, .paperCard: .file
        }
    }
}

/// One present field of a card, as the review lists it and the diff
/// compares it.
nonisolated struct CardField: Equatable, Sendable {
    let id: String
    let label: String
    let value: String
}

/// Field ids and display forms. Custom fields are `custom:<label>`.
nonisolated enum CardFields {
    static let name = "name"
    static let company = "company"
    static let pronouns = "pronouns"
    static let title = "title"
    static let phone = "phone"
    static let email = "email"
    static let website = "website"
    static let github = "github"
    static let linkedin = "linkedin"
    static let mastodon = "mastodon"
    static let signal = "signal"
    static let calendly = "calendly"
    static let ssh = "ssh"
    static let gpgFingerprint = "gpgFingerprint"
    static let photo = "photo"
    static let gpgKey = "gpgKey"
    static let customPrefix = "custom:"

    static func customID(_ label: String) -> String {
        customPrefix + label
    }

    static func customLabel(_ id: String) -> String? {
        guard id.hasPrefix(customPrefix) else { return nil }
        return String(id.dropFirst(customPrefix.count))
    }

    /// Photo and GPG key: never in a QR, never listed in a diff.
    static func isHeavy(_ id: String) -> Bool {
        id == photo || id == gpgKey
    }

    /// Every present field in registry order, except that pronouns follow the
    /// name and a title precedes the company, where a card reads them.
    static func present(in card: Card) -> [CardField] {
        var fields: [CardField] = []
        if let value = card.name { fields.append(CardField(id: name, label: String(localized: "Name"), value: value)) }
        if let value = card.pronouns { fields.append(CardField(id: pronouns, label: String(localized: "Pronouns"), value: value)) }
        if let value = card.title { fields.append(CardField(id: title, label: String(localized: "Title"), value: value)) }
        if let value = card.company { fields.append(CardField(id: company, label: String(localized: "Company"), value: value)) }
        if let value = card.phone { fields.append(CardField(id: phone, label: String(localized: "Phone"), value: value)) }
        if let value = card.email { fields.append(CardField(id: email, label: String(localized: "Email"), value: value)) }
        if let value = card.website {
            fields.append(CardField(id: website, label: String(localized: "Website"),
                                    value: CanonicalURI.website(value.address, insecure: value.insecure)))
        }
        if let value = card.github { fields.append(CardField(id: github, label: String(localized: "GitHub"), value: value)) }
        if let value = card.linkedin { fields.append(CardField(id: linkedin, label: String(localized: "LinkedIn"), value: value)) }
        if let value = card.mastodon { fields.append(CardField(id: mastodon, label: String(localized: "Mastodon"), value: value)) }
        if let value = card.signal { fields.append(CardField(id: signal, label: String(localized: "Signal"), value: display(signal: value))) }
        if let value = card.calendly { fields.append(CardField(id: calendly, label: String(localized: "Calendly"), value: value)) }
        if let value = card.ssh { fields.append(CardField(id: ssh, label: String(localized: "SSH key"), value: display(ssh: value))) }
        if let value = card.gpgFingerprint {
            fields.append(CardField(id: gpgFingerprint, label: String(localized: "GPG fingerprint"), value: display(gpgFingerprint: value)))
        }
        for field in card.custom {
            fields.append(CardField(id: customID(field.label), label: field.label, value: field.value))
        }
        if let value = card.photo { fields.append(CardField(id: photo, label: String(localized: "Photo"), value: Int64(value.count).formatted(.byteCount(style: .file)))) }
        if let value = card.gpgKey { fields.append(CardField(id: gpgKey, label: String(localized: "GPG key"), value: Int64(value.count).formatted(.byteCount(style: .file)))) }
        return fields
    }

    /// `card` reduced to the fields in `ids`. Structure, colour, key,
    /// signature and flags are kept, so nothing removed leaves a trace
    /// beyond the fields themselves.
    static func card(_ card: Card, keeping ids: Set<String>) -> Card {
        var out = Card(personaID: card.personaID, issuedDay: card.issuedDay)
        out.flags = card.flags
        out.publicKey = card.publicKey
        out.signature = card.signature
        out.color = card.color
        out.keyFingerprint = card.keyFingerprint
        out.seq = card.seq
        out.minReader = card.minReader
        if ids.contains(name) { out.name = card.name }
        if ids.contains(company) { out.company = card.company }
        if ids.contains(pronouns) { out.pronouns = card.pronouns }
        if ids.contains(title) { out.title = card.title }
        if ids.contains(phone) { out.phone = card.phone }
        if ids.contains(email) { out.email = card.email }
        if ids.contains(website) { out.website = card.website }
        if ids.contains(github) { out.github = card.github }
        if ids.contains(linkedin) { out.linkedin = card.linkedin }
        if ids.contains(mastodon) { out.mastodon = card.mastodon }
        if ids.contains(signal) { out.signal = card.signal }
        if ids.contains(calendly) { out.calendly = card.calendly }
        if ids.contains(ssh) { out.ssh = card.ssh }
        if ids.contains(gpgFingerprint) { out.gpgFingerprint = card.gpgFingerprint }
        out.custom = card.custom.filter { ids.contains(customID($0.label)) }
        if ids.contains(photo) { out.photo = card.photo }
        if ids.contains(gpgKey) { out.gpgKey = card.gpgKey }
        return out
    }

    static func display(signal: SignalField) -> String {
        switch signal {
        case .username(let bytes):
            return "https://signal.me/#eu/" + Base64.encode(bytes, url: true)
        case .phone(let number):
            return "https://signal.me/#p/" + number
        }
    }

    /// The authorized_keys line, or for RSA the type and fingerprint.
    static func display(ssh: SSHKeyField) -> String {
        guard let kind = SSHPublicKey.Kind(rawValue: ssh.kind) else { return Hex.string(ssh.bytes) }
        if kind == .rsa {
            return kind.typeName + " " + SSHPublicKey.fingerprintString(sha256: ssh.bytes)
        }
        guard let key = try? SSHPublicKey(kind: kind, inlineBytes: ssh.bytes) else { return Hex.string(ssh.bytes) }
        return key.authorizedKeysLine()
    }

    static func display(gpgFingerprint: [UInt8]) -> String {
        guard let fingerprint = try? GPGFingerprint(bytes: gpgFingerprint) else { return Hex.string(gpgFingerprint) }
        return fingerprint.formatted
    }
}

/// What the review sheet shows before anything is saved: every field that
/// passed screening, with its warning, and what was left out and why.
nonisolated struct Review: Identifiable, Equatable, Sendable {
    nonisolated struct Item: Identifiable, Equatable, Sendable {
        let id: String
        let label: String
        let value: String
        let verdict: Verdict
        var included: Bool
    }

    nonisolated enum Signature: Equatable, Sendable {
        case valid, invalid, unsigned, compact
    }

    let id: UUID
    /// The card as received.
    let card: Card
    let source: CardSource
    var items: [Item]
    /// "Label: reason" for every field screening removed, and for a card
    /// that is not Hatband's, every value withheld for hiding a character.
    var dropped: [String]
    let signature: Signature
    let existing: Person?
    let outcome: Merge.Outcome
    /// The received certificate hashes to the card's fingerprint.
    let gpgKeyVerified: Bool
    /// For an `.update` outcome: replace the stored card, or keep it and
    /// add the meeting alone.
    var updateCard = true
    /// For a card that is not Hatband's: the editable fields it was built
    /// from. The sheet edits these and rebuilds `card` on Save.
    var foreign: ForeignDraft?
    /// The names of people already in People who may be this one, on the
    /// other side of the signed/unsigned line (`Merge.lookalikes`). Shown as
    /// a hint; the two are kept apart regardless.
    var lookalikes: [String] = []

    /// The card with excluded and dropped fields removed.
    var acceptedCard: Card {
        CardFields.card(card, keeping: Set(items.filter { $0.included }.map { $0.id }))
    }

    /// Screens every present field under `Limits.qr` for scan and photo,
    /// `Limits.file` otherwise. Rejections become `dropped`; warnings stay
    /// on their item. The GPG key survives only when it hashes to key 12.
    /// `id` is worth passing when a review is rebuilt for a sheet that is
    /// already up: `.sheet(item:)` keys on it, so a fresh one tears the sheet
    /// down and takes the place, note and tags the reader typed with it.
    /// A card made for a newer reader lists nothing and is `.rejected`, which
    /// the sheet and `save` both refuse.
    static func make(card: Card, source: CardSource, people: [Person], id: UUID = UUID()) -> Review {
        let existing = people.first { $0.personaID == card.personaID }
        if card.needsNewerReader {
            return Review(id: id, card: card, source: source, items: [], dropped: [], signature: .unsigned,
                          existing: existing, outcome: .rejected(AppError.newerCard.message), gpgKeyVerified: false)
        }
        let limits = source.limits
        let customCount = FieldValidator.customCount(card.custom.count, limits: limits)
        var items: [Item] = []
        var dropped: [String] = []
        var gpgKeyVerified = false
        for field in CardFields.present(in: card) {
            var verdict = Review.verdict(for: field, in: card, limits: limits)
            if CardFields.customLabel(field.id) != nil {
                verdict = customCount.merged(with: verdict)
            }
            switch verdict {
            case .reject(let reason):
                dropped.append(String(localized: "\(field.label): \(VerdictWords.reason(reason))",
                                      comment: "A field left off the card, and why"))
            case .ok, .warning:
                items.append(Item(id: field.id, label: field.label, value: field.value, verdict: verdict, included: true))
                if field.id == CardFields.gpgKey {
                    gpgKeyVerified = true
                }
            }
        }
        let signature: Signature
        if card.isCompact {
            signature = .compact
        } else if card.publicKey == nil, card.signature == nil {
            signature = .unsigned
        } else {
            signature = card.signatureIsValid ? .valid : .invalid
        }
        let outcome = Merge.outcome(existing: existing, incoming: card, source: source)
        var review = Review(id: id, card: card, source: source, items: items, dropped: dropped, signature: signature,
                            existing: existing, outcome: outcome, gpgKeyVerified: gpgKeyVerified)
        if outcome == .new {
            review.lookalikes = Merge.lookalikes(of: card, foreign: source.isForeign, among: people)
                .compactMap { $0.card.name }
        }
        return review
    }

    /// A card that is not Hatband's (`CardSource.isForeign`): the unsigned
    /// card the draft makes under `personaID`, screened as any card is, with
    /// the draft kept for the sheet to edit. A rebuild on Save passes the
    /// same id, day and review id.
    static func make(foreign draft: ForeignDraft, source: CardSource, people: [Person], personaID: [UInt8],
                     issuedDay: UInt32, id: UUID = UUID()) -> Review {
        let card = draft.card(personaID: personaID, issuedDay: issuedDay, limits: source.limits)
        var review = make(card: card, source: source, people: people, id: id)
        review.foreign = draft
        review.dropped = draft.withheld + review.dropped
        return review
    }

    private static func verdict(for field: CardField, in card: Card, limits: Limits) -> Verdict {
        switch field.id {
        case CardFields.name:
            return FieldValidator.name(card.name ?? "", limits: limits)
        case CardFields.company:
            return FieldValidator.company(card.company ?? "", limits: limits)
        case CardFields.pronouns:
            return FieldValidator.pronouns(card.pronouns ?? "", limits: limits)
        case CardFields.title:
            return FieldValidator.title(card.title ?? "", limits: limits)
        case CardFields.phone:
            return FieldValidator.phone(card.phone ?? "", limits: limits)
        case CardFields.email:
            return FieldValidator.email(card.email ?? "", limits: limits)
        case CardFields.website:
            guard let website = card.website else { return .reject("empty") }
            let verdict = FieldValidator.website(website.address, limits: limits)
            return website.insecure ? verdict.merged(with: .warning("not encrypted")) : verdict
        case CardFields.github:
            return FieldValidator.handle(card.github ?? "", limits: limits)
        case CardFields.linkedin:
            return FieldValidator.handle(card.linkedin ?? "", limits: limits)
        case CardFields.mastodon:
            return FieldValidator.handle(card.mastodon ?? "", limits: limits)
        case CardFields.calendly:
            return FieldValidator.handle(card.calendly ?? "", limits: limits)
        case CardFields.signal:
            return signalVerdict(card.signal, limits: limits)
        case CardFields.ssh:
            return sshVerdict(card.ssh)
        case CardFields.gpgFingerprint:
            return card.gpgFingerprint == nil ? .reject("empty") : .ok
        case CardFields.photo:
            return FieldValidator.photo(byteCount: card.photo?.count ?? 0, limits: limits)
        case CardFields.gpgKey:
            return gpgKeyVerdict(card, limits: limits)
        default:
            guard let label = CardFields.customLabel(field.id),
                  let custom = card.custom.first(where: { $0.label == label })
            else { return .reject("unknown field") }
            return FieldValidator.customLabel(custom.label, limits: limits)
                .merged(with: FieldValidator.customValue(custom.value, kind: custom.kind, limits: limits))
        }
    }

    /// The stored link must parse as a signal.me link and pass the URL policy.
    private static func signalVerdict(_ signal: SignalField?, limits: Limits) -> Verdict {
        guard let signal else { return .reject("empty") }
        let link: SignalLink
        do {
            switch signal {
            case .username(let bytes):
                link = try SignalLink(username: bytes)
            case .phone(let number):
                link = try SignalLink(phone: number)
            }
        } catch {
            return .reject("not a signal.me link")
        }
        return FieldValidator.signalURL(link.url, limits: limits)
    }

    /// Inline keys must rebuild into a well-formed OpenSSH key; an RSA entry
    /// must be a 32-byte fingerprint.
    private static func sshVerdict(_ ssh: SSHKeyField?) -> Verdict {
        guard let ssh, let kind = SSHPublicKey.Kind(rawValue: ssh.kind) else { return .reject("unknown key type") }
        if kind == .rsa {
            return ssh.bytes.count == 32 ? .ok : .reject("not a SHA-256 fingerprint")
        }
        guard (try? SSHPublicKey(kind: kind, inlineBytes: ssh.bytes)) != nil else { return .reject("invalid key") }
        return .ok
    }

    /// Size under the form's cap, then the certificate must hash to key 12.
    private static func gpgKeyVerdict(_ card: Card, limits: Limits) -> Verdict {
        guard let key = card.gpgKey else { return .reject("empty") }
        let size = FieldValidator.gpgKey(byteCount: key.count, limits: limits)
        guard size.isAccepted else { return size }
        guard let fingerprint = card.gpgFingerprint else { return .reject("no fingerprint on the card") }
        guard OpenPGP.fingerprint(ofCertificate: key) == fingerprint else { return .reject("does not match the fingerprint") }
        return size
    }
}
