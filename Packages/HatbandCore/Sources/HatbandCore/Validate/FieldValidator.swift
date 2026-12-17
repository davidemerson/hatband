/// One check per field, composing `TextCheck`, `Confusables` and `URLPolicy`
/// under a `Limits` preset. Absent fields are never checked; a present one
/// must be usable as stored (see the HB1 field registry for stored forms).
public enum FieldValidator {
    public static func name(_ s: String, limits: Limits) -> Verdict {
        TextCheck.check(s, maxBytes: limits.name)
    }

    public static func company(_ s: String, limits: Limits) -> Verdict {
        TextCheck.check(s, maxBytes: limits.company)
    }

    /// Free text on one line, like the name: no form is imposed.
    public static func pronouns(_ s: String, limits: Limits) -> Verdict {
        TextCheck.check(s, maxBytes: limits.pronouns)
    }

    public static func title(_ s: String, limits: Limits) -> Verdict {
        TextCheck.check(s, maxBytes: limits.title)
    }

    public static func email(_ s: String, limits: Limits) -> Verdict {
        email(s, maxBytes: limits.email)
    }

    /// Stored form is strict E.164: `+` and digits, no separators.
    public static func phone(_ s: String, limits: Limits) -> Verdict {
        phone(s, maxBytes: limits.phone)
    }

    /// Stored without a scheme (`nnix.com/~bloom`); checked as its https URL.
    /// A scheme of its own is refused, whether `https://x`, `javascript:x`
    /// or `http:x`; `host:port` is not one, and a `://` past the authority
    /// is a URL inside the path or query.
    public static func website(_ s: String, limits: Limits) -> Verdict {
        if let failure = asciiPrelude(s, maxBytes: limits.website) { return failure }
        guard !s.utf8.starts(with: "//".utf8), !hasScheme(s) else { return .reject("scheme in website") }
        return URLPolicy.verdict(for: "https://" + s)
    }

    /// A GitHub, LinkedIn or Calendly identifier (`bloom`, `bloom/coffee`),
    /// or a Mastodon `user@instance`, also as pasted with a leading `@`.
    /// ASCII only: every one of these sites keeps its identifiers in ASCII,
    /// and a look-alike here is a phishing link.
    public static func handle(_ s: String, limits: Limits) -> Verdict {
        if let failure = asciiPrelude(s, maxBytes: limits.handle) { return failure }
        var bytes = Array(s.utf8)[...]
        var verdict = Verdict.ok
        if bytes.first == UInt8(ascii: "@"), bytes.dropFirst().contains(UInt8(ascii: "@")) {
            bytes = bytes.dropFirst()
            verdict = .warning("leading @, use “\(String(decoding: bytes, as: UTF8.self))”")
        }
        if let at = bytes.firstIndex(of: UInt8(ascii: "@")) {
            guard at > bytes.startIndex, isSlug(bytes[..<at]) else { return .reject("invalid handle") }
            return verdict.merged(with: Confusables.domainVerdict(String(decoding: bytes[(at + 1)...], as: UTF8.self)))
        }
        guard isSlug(bytes) else { return .reject("invalid handle") }
        return verdict
    }

    /// A pasted `signal.me` link: `#p/+E.164` (discloses the number) or
    /// `#eu/<username token>`. The prefix is matched byte by byte in any
    /// ASCII letter case; the fragment keeps its case.
    public static func signalURL(_ s: String, limits: Limits) -> Verdict {
        if let failure = asciiPrelude(s, maxBytes: limits.signalURL) { return failure }
        let verdict = URLPolicy.verdict(for: s)
        guard verdict.isAccepted else { return verdict }
        let head = "https://signal.me/#".utf8
        let bytes = Array(s.utf8)
        guard bytes.prefix(head.count).elementsEqual(head, by: { asciiLowercased($0) == $1 })
        else { return .reject("not a signal.me link") }
        let fragment = bytes[head.count...]
        if fragment.starts(with: "p/".utf8), URLPolicy.isE164(fragment.dropFirst(2)) { return verdict }
        if fragment.starts(with: "eu/".utf8), fragment.count > 3, fragment.dropFirst(3).allSatisfy(isBase64URLByte) { return verdict }
        return .reject("not a signal.me link")
    }

    public static func customLabel(_ s: String, limits: Limits) -> Verdict {
        TextCheck.check(s, maxBytes: limits.customLabel)
    }

    /// Text may span lines (an address); the other kinds are checked as the
    /// link, address or number they claim to be. A key is printable ASCII,
    /// the shape of every `ssh-…`, `age1…` and fingerprint line.
    public static func customValue(_ s: String, kind: CustomKind, limits: Limits) -> Verdict {
        guard limits.customKinds.contains(kind) else { return .reject("kind not allowed") }
        switch kind {
        case .text:
            return TextCheck.check(s, maxBytes: limits.customValue, allowNewlines: true)
        case .url:
            guard s.utf8.count <= limits.customValue else { return .reject("over \(limits.customValue) bytes") }
            return URLPolicy.verdict(for: s)
        case .email:
            return email(s, maxBytes: limits.customValue)
        case .phone:
            return phone(s, maxBytes: limits.customValue)
        case .key:
            let verdict = TextCheck.check(s, maxBytes: limits.customValue)
            guard verdict.isAccepted else { return verdict }
            guard s.utf8.allSatisfy({ $0 < 0x80 }) else { return .reject("non-ASCII character") }
            return verdict
        }
    }

    public static func customCount(_ count: Int, limits: Limits) -> Verdict {
        guard count >= 0 else { return .reject("negative count") }
        return count <= limits.customFields ? .ok : .reject("more than \(limits.customFields) custom fields")
    }

    public static func photo(byteCount: Int, limits: Limits) -> Verdict {
        blob(byteCount, cap: limits.photoBytes, what: "photo")
    }

    public static func gpgKey(byteCount: Int, limits: Limits) -> Verdict {
        blob(byteCount, cap: limits.gpgKeyBytes, what: "key")
    }

    public static func payload(byteCount: Int, limits: Limits) -> Verdict {
        guard byteCount >= 0 else { return .reject("negative size") }
        return byteCount <= limits.payloadBytes ? .ok : .reject("over \(limits.payloadBytes) bytes")
    }

    public static func nesting(depth: Int, limits: Limits) -> Verdict {
        guard depth >= 0 else { return .reject("negative depth") }
        return depth <= limits.nesting ? .ok : .reject("nested deeper than \(limits.nesting)")
    }

    // MARK: - Shared

    /// For ASCII-only fields: non-empty, within the cap, nothing hidden, and
    /// nothing outside ASCII, naming the look-alike when there is one. Nil
    /// when the field passes.
    private static func asciiPrelude(_ s: String, maxBytes: Int) -> Verdict? {
        guard !s.isEmpty else { return .reject("empty") }
        guard s.utf8.count <= maxBytes else { return .reject("over \(maxBytes) bytes") }
        if let problem = TextCheck.problem(in: s) { return .reject(problem) }
        guard s.utf8.allSatisfy({ $0 < 0x80 }) else {
            if let skeleton = Confusables.looksLikeASCII(s) {
                return .reject("non-ASCII character, looks like “\(skeleton)”")
            }
            return .reject("non-ASCII character")
        }
        return nil
    }

    private static func email(_ s: String, maxBytes: Int) -> Verdict {
        if let failure = asciiPrelude(s, maxBytes: maxBytes) { return failure }
        return URLPolicy.address(Array(s.utf8)[...], or: "not an email address")
    }

    private static func phone(_ s: String, maxBytes: Int) -> Verdict {
        if let failure = asciiPrelude(s, maxBytes: maxBytes) { return failure }
        return URLPolicy.isE164(s.utf8) ? .ok : .reject("not an E.164 number")
    }

    private static func blob(_ count: Int, cap: Int, what: String) -> Verdict {
        guard cap > 0 else { return .reject("no \(what) in this form") }
        guard count > 0 else { return .reject("empty") }
        guard count <= cap else { return .reject("\(what) over \(cap) bytes") }
        return .ok
    }

    /// Letters, digits and `_`, separated by single `.`, `-` or `/`
    /// (Calendly paths), starting and ending on a word character.
    private static func isSlug(_ bytes: ArraySlice<UInt8>) -> Bool {
        guard let first = bytes.first, let last = bytes.last, isWordByte(first), isWordByte(last) else { return false }
        var afterSeparator = false
        for b in bytes {
            if isWordByte(b) {
                afterSeparator = false
                continue
            }
            guard "._-/".utf8.contains(b), !afterSeparator else { return false }
            afterSeparator = true
        }
        return true
    }

    /// A colon in the authority (before the first `/`, `?` or `#`) that is
    /// neither followed by a port nor preceded by a dotted host: `http:x`
    /// and `javascript:x` are schemes, `localhost:8080` and `nnix.com:abc`
    /// are hosts, the second with a bad port.
    private static func hasScheme(_ s: String) -> Bool {
        let authority = s.utf8.prefix { !"/?#".utf8.contains($0) }
        guard let colon = authority.firstIndex(of: UInt8(ascii: ":")) else { return false }
        let port = authority[authority.index(after: colon)...]
        if (1...5).contains(port.count), port.allSatisfy(isDigit) { return false }
        return !authority[..<colon].contains(UInt8(ascii: "."))
    }

    private static func isWordByte(_ b: UInt8) -> Bool {
        isAlphanumeric(b) || b == UInt8(ascii: "_")
    }

    private static func isAlphanumeric(_ b: UInt8) -> Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(b) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(b)
            || isDigit(b)
    }

    private static func isDigit(_ b: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(b)
    }

    private static func asciiLowercased(_ b: UInt8) -> UInt8 {
        (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(b) ? b | 0x20 : b
    }

    private static func isBase64URLByte(_ b: UInt8) -> Bool {
        isAlphanumeric(b) || b == UInt8(ascii: "-") || b == UInt8(ascii: "_") || b == UInt8(ascii: "=")
    }
}
