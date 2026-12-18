import Foundation
import HatbandCore

/// The editor's text, and the profile it commits to.
nonisolated struct ProfileDraft: Equatable {
    nonisolated struct CustomDraft: Identifiable, Equatable {
        let id: UUID
        var label: String
        var value: String
        var kind: CustomKind
    }

    nonisolated struct Commit {
        /// Nil while any field has a problem.
        var profile: Profile?
        var problems: [String: String]
        var warnings: [String: String]
    }

    var name = ""
    var pronouns = ""
    var title = ""
    var company = ""
    var phone = ""
    var email = ""
    var website = ""
    var github = ""
    var linkedin = ""
    var mastodon = ""
    var signal = ""
    var calendly = ""
    var ssh = ""
    var gpgFingerprint = ""
    var gpgKey = ""
    var photo: [UInt8]?
    var custom: [CustomDraft] = []
    /// An RSA key has no line to show; it stays here until removed.
    var storedSSH: SSHKeyField?
    /// The certificate already on file, kept until removed or replaced.
    var storedGPGKey: [UInt8]?

    init() {}

    init(profile: Profile) {
        name = profile.name ?? ""
        pronouns = profile.pronouns ?? ""
        title = profile.title ?? ""
        company = profile.company ?? ""
        phone = profile.phone ?? ""
        email = profile.email ?? ""
        if let site = profile.website {
            website = site.insecure ? "http://" + site.address : site.address
        }
        github = profile.github ?? ""
        linkedin = profile.linkedin ?? ""
        mastodon = profile.mastodon ?? ""
        calendly = profile.calendly ?? ""
        switch profile.signal {
        case .username(let bytes)?:
            signal = (try? SignalLink(username: bytes))?.url ?? ""
        case .phone(let number)?:
            signal = (try? SignalLink(phone: number))?.url ?? ""
        case nil:
            break
        }
        if let field = profile.ssh {
            if let line = Links.authorizedKeysLine(field) {
                ssh = line
            } else {
                storedSSH = field
            }
        }
        if let bytes = profile.gpgFingerprint {
            gpgFingerprint = (try? GPGFingerprint(bytes: bytes))?.formatted ?? ""
        }
        storedGPGKey = profile.gpgKey
        photo = profile.photo
        custom = profile.custom.map { CustomDraft(id: UUID(), label: $0.label, value: $0.value, kind: $0.kind) }
    }

    /// The profile the fields describe, or what is wrong with them, field
    /// by field. A blank field is an absent one.
    ///
    /// Every channel is normalised and then judged by the same validator a
    /// recipient's phone runs over the card. The two disagree — `Normalize`
    /// takes an IDN host and an email whose local part has a slash, and
    /// `FieldValidator` refuses both — so judging by the normaliser alone let
    /// you save a tidy-looking row that was dead text on your own card and
    /// landed in the recipient's "Left out" list.
    func commit() -> Commit {
        var profile = Profile()
        var problems: [String: String] = [:]
        var warnings: [String: String] = [:]

        func apply(_ verdict: Verdict, _ key: String) -> Bool {
            switch verdict {
            case .ok:
                return true
            case .warning(let text):
                warnings[key] = VerdictWords.reason(text)
                return true
            case .reject(let text):
                problems[key] = VerdictWords.reason(text)
                return false
            }
        }

        let trimmedName = ProfileDraft.trim(name)
        if trimmedName.isEmpty {
            problems["name"] = String(localized: "A name is needed.")
        } else if apply(FieldValidator.name(trimmedName, limits: .file), "name") {
            profile.name = trimmedName
        }
        // The same caps and character checks a recipient's phone applies, so
        // nothing typed here lands in their "Left out" list.
        let trimmedPronouns = ProfileDraft.trim(pronouns)
        if !trimmedPronouns.isEmpty, apply(FieldValidator.pronouns(trimmedPronouns, limits: .file), "pronouns") {
            profile.pronouns = trimmedPronouns
        }
        let trimmedTitle = ProfileDraft.trim(title)
        if !trimmedTitle.isEmpty, apply(FieldValidator.title(trimmedTitle, limits: .file), "title") {
            profile.title = trimmedTitle
        }
        let trimmedCompany = ProfileDraft.trim(company)
        if !trimmedCompany.isEmpty, apply(FieldValidator.company(trimmedCompany, limits: .file), "company") {
            profile.company = trimmedCompany
        }
        if !ProfileDraft.trim(phone).isEmpty {
            do {
                let number = try Normalize.phone(phone)
                if apply(FieldValidator.phone(number, limits: .file), "phone") {
                    profile.phone = number
                }
            } catch {
                problems["phone"] = ProfileDraft.describe(error)
            }
        }
        if !ProfileDraft.trim(email).isEmpty {
            do {
                let address = try Normalize.email(email)
                if apply(FieldValidator.email(address, limits: .file), "email") {
                    profile.email = address
                }
            } catch {
                problems["email"] = ProfileDraft.describe(error)
            }
        }
        if !ProfileDraft.trim(website).isEmpty {
            do {
                let site = try Normalize.website(website)
                if apply(FieldValidator.website(site.address, limits: .file), "website") {
                    profile.website = Website(address: site.address, insecure: site.insecure)
                    if site.insecure {
                        warnings["website"] = String(localized: "Reachable only over http; the card says so.")
                    }
                }
            } catch {
                problems["website"] = ProfileDraft.describe(error)
            }
        }
        if !ProfileDraft.trim(github).isEmpty {
            do {
                let user = try Normalize.github(github)
                if apply(FieldValidator.handle(user, limits: .file), "github") {
                    profile.github = user
                }
            } catch {
                problems["github"] = ProfileDraft.describe(error)
            }
        }
        if !ProfileDraft.trim(linkedin).isEmpty {
            do {
                let slug = try Normalize.linkedin(linkedin)
                if apply(FieldValidator.handle(slug, limits: .file), "linkedin") {
                    profile.linkedin = slug
                }
            } catch {
                problems["linkedin"] = ProfileDraft.describe(error)
            }
        }
        if !ProfileDraft.trim(mastodon).isEmpty {
            do {
                let handle = try Normalize.mastodon(mastodon)
                if apply(FieldValidator.handle(handle, limits: .file), "mastodon") {
                    profile.mastodon = handle
                }
            } catch {
                problems["mastodon"] = ProfileDraft.describe(error)
            }
        }
        if !ProfileDraft.trim(calendly).isEmpty {
            do {
                let path = try Normalize.calendly(calendly)
                if apply(FieldValidator.handle(path, limits: .file), "calendly") {
                    profile.calendly = path
                }
            } catch {
                problems["calendly"] = ProfileDraft.describe(error)
            }
        }
        if !ProfileDraft.trim(signal).isEmpty {
            do {
                let link = try SignalLink.parse(signal)
                switch link.kind {
                case .username(let bytes):
                    profile.signal = .username(bytes)
                case .phone(let number):
                    profile.signal = .phone(number)
                }
            } catch {
                problems["signal"] = ProfileDraft.describe(error)
            }
        }

        if !ProfileDraft.trim(ssh).isEmpty {
            if PrivateKeyScan.looksPrivate(ssh) {
                problems["ssh"] = PrivateKeyScan.refusal
            } else {
                do {
                    let key = try SSHPublicKey(line: ssh)
                    profile.ssh = SSHKeyField(kind: key.kind.rawValue, bytes: key.storedBytes)
                } catch {
                    problems["ssh"] = ProfileDraft.describeSSH(error)
                }
            }
        } else {
            profile.ssh = storedSSH
        }

        var fingerprint: [UInt8]?
        if !ProfileDraft.trim(gpgFingerprint).isEmpty {
            do {
                fingerprint = try Normalize.gpgFingerprint(gpgFingerprint).bytes
                profile.gpgFingerprint = fingerprint
            } catch {
                problems["gpgFingerprint"] = ProfileDraft.describe(error)
            }
        }
        var certificate = storedGPGKey
        if !ProfileDraft.trim(gpgKey).isEmpty {
            if PrivateKeyScan.looksPrivate(gpgKey) {
                certificate = nil
                problems["gpgKey"] = PrivateKeyScan.refusal
            } else {
                certificate = OpenPGP.dearmor(gpgKey)
                if certificate == nil {
                    problems["gpgKey"] = String(localized: "Not an armored OpenPGP public key.")
                }
            }
        }
        if let certificate, apply(FieldValidator.gpgKey(byteCount: certificate.count, limits: .file), "gpgKey"),
           problems["gpgFingerprint"] == nil {
            if let fingerprint {
                if OpenPGP.fingerprint(ofCertificate: certificate) == fingerprint {
                    profile.gpgKey = certificate
                } else {
                    problems["gpgKey"] = String(localized: "This key does not hash to the fingerprint above.")
                }
            } else {
                problems["gpgKey"] = String(localized: "Enter the key's fingerprint first.")
            }
        }

        if let photo, apply(FieldValidator.photo(byteCount: photo.count, limits: .file), "photo") {
            profile.photo = photo
        }

        _ = apply(FieldValidator.customCount(custom.count, limits: .file), "custom")
        var fields: [CustomField] = []
        var seenLabels: Set<String> = []
        for item in custom {
            let key = "custom-\(item.id.uuidString)"
            let label = ProfileDraft.trim(item.label)
            var value = ProfileDraft.trim(item.value)
            guard apply(FieldValidator.customLabel(label, limits: .file), key) else { continue }
            // A persona picks its custom fields by label, and a card names them
            // the same way, so two fields sharing one cannot be told apart on
            // either side of a scan.
            guard apply(seenLabels.insert(label).inserted ? .ok : .reject("another field has this label"), key)
            else { continue }
            if item.kind == .phone, let number = try? Normalize.phone(value) {
                value = number
            }
            if item.kind == .email, let address = try? Normalize.email(value) {
                value = address
            }
            if item.kind == .key, PrivateKeyScan.looksPrivate(value) {
                _ = apply(.reject(PrivateKeyScan.refusal), key)
                continue
            }
            guard apply(FieldValidator.customValue(value, kind: item.kind, limits: .file), key) else { continue }
            fields.append(CustomField(label: label, value: value, kind: item.kind))
        }
        profile.custom = fields

        return Commit(profile: problems.isEmpty ? profile : nil, problems: problems, warnings: warnings)
    }

    /// Which labels were renamed in this editing session, old to new. A
    /// persona keeps its custom fields as a set of labels, so a rename reads
    /// as a delete and an add and silently drops the field from every card.
    /// The row ids are stable for the session, which is what makes a rename
    /// tellable from a delete.
    static func renamedLabels(from original: [UUID: String], to current: [CustomDraft]) -> [String: String] {
        var renamed: [String: String] = [:]
        for item in current {
            let label = trim(item.label)
            guard let was = original[item.id], was != label, !label.isEmpty else { continue }
            renamed[was] = label
        }
        return renamed
    }

    /// What a channel becomes when someone uses it. A slug is stored bare and
    /// the card expands it, so without this the reader types `lbloom` and has
    /// no way of knowing it turns into a working link. Nil while the text does
    /// not normalise, which is the editor's other messages' job to explain.
    ///
    /// LinkedIn has a branch nobody guesses: a stored `company/<slug>` keeps
    /// its prefix, everything else is a person and gets `/in/`.
    static func preview(key: String, text: String) -> String? {
        let input = trim(text)
        guard !input.isEmpty else { return nil }
        switch key {
        case "github":
            return (try? Normalize.github(input)).map(CanonicalURI.github)
        case "linkedin":
            return (try? Normalize.linkedin(input)).map(CanonicalURI.linkedin)
        case "calendly":
            return (try? Normalize.calendly(input)).map(CanonicalURI.calendly)
        case "mastodon":
            return (try? Normalize.mastodon(input)).flatMap { CanonicalURI.mastodon($0)?.profile }
        case "website":
            return (try? Normalize.website(input)).map { CanonicalURI.website($0.address, insecure: $0.insecure) }
        default:
            return nil
        }
    }

    /// The draft's text for a field key, for the few places that work by key
    /// rather than by binding.
    func value(for key: String) -> String {
        switch key {
        case "phone": return phone
        case "email": return email
        case "website": return website
        case "github": return github
        case "linkedin": return linkedin
        case "mastodon": return mastodon
        case "calendly": return calendly
        default: return ""
        }
    }

    /// The one request that answers whether a handle is real, for the two
    /// services that answer honestly without an account. Both hosts are
    /// already named on the trust page, and both are reached only from a
    /// tapped button. LinkedIn refuses unauthenticated profile requests and
    /// Calendly answers with a page rather than an answer, so neither is
    /// offered a check: their link is shown and left at that.
    static func checkTarget(key: String, text: String) -> FetchTarget? {
        let input = trim(text)
        guard !input.isEmpty else { return nil }
        switch key {
        case "github":
            return (try? Normalize.github(input)).map { FetchTarget.githubKeys(user: $0) }
        case "mastodon":
            guard let handle = try? Normalize.mastodon(input) else { return nil }
            let scalars = Substring(handle).unicodeScalars
            guard let at = scalars.lastIndex(of: "@"), at != scalars.startIndex else { return nil }
            let user = String(String.UnicodeScalarView(scalars[..<at]))
            let instance = String(String.UnicodeScalarView(scalars[scalars.index(after: at)...]))
            guard !user.isEmpty, !instance.isEmpty else { return nil }
            return .mastodonLookup(user: user, instance: instance)
        default:
            return nil
        }
    }

    // MARK: - Words

    static func trim(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func describe(_ error: any Error) -> String {
        guard let error = error as? Normalize.Error else { return String(describing: error) }
        switch error {
        case .empty: return String(localized: "Empty.")
        case .invalidCharacter(let character): return String(localized: "Cannot contain “\(String(character))”.")
        case .missingPlus: return String(localized: "Start with + and the country code.")
        case .invalidCountryCode: return String(localized: "The country code cannot start with 0.")
        case .tooShort: return String(localized: "Too short.")
        case .tooLong: return String(localized: "Too long.")
        case .missingAt: return String(localized: "Needs an @.")
        case .multipleAt: return String(localized: "Only one @.")
        case .invalidLocalPart: return String(localized: "The part before the @ is not valid.")
        case .invalidHost: return String(localized: "Not a valid host name.")
        case .unsupportedScheme(let scheme): return String(localized: "\(scheme): links are not allowed.")
        case .userinfo: return String(localized: "No user name or password in a link.")
        case .wrongHost(let host): return String(localized: "Not the site expected here: \(host).")
        case .invalidUsername: return String(localized: "Not a valid user name.")
        case .invalidPath: return String(localized: "Not a valid path.")
        case .invalidHex: return String(localized: "Hex digits only, an even number of them.")
        case .wrongLength(let count): return String(localized: "Wrong length: \(count).")
        }
    }

    static func describeSSH(_ error: any Error) -> String {
        guard let error = error as? SSHPublicKey.Error else { return String(describing: error) }
        switch error {
        case .malformedLine: return String(localized: "Paste the whole line: type, base64 and comment.")
        case .invalidBase64: return String(localized: "The key data is not valid base64.")
        case .optionsNotSupported: return String(localized: "Remove the options before the key type.")
        case .unsupportedType(let type): return String(localized: "\(type) keys are not supported.")
        case .securityKey: return String(localized: "Security-key (FIDO) keys cannot be carried on a card.")
        case .typeMismatch: return String(localized: "The type does not match the key data.")
        case .malformedBlob: return String(localized: "The key data is malformed.")
        case .wrongKeyLength: return String(localized: "The key is the wrong length.")
        case .invalidPoint: return String(localized: "The key is not a point on its curve.")
        case .trailingBytes: return String(localized: "The key data has trailing bytes.")
        case .notInlinable: return String(localized: "RSA keys travel as a fingerprint only.")
        }
    }
}
