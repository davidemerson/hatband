/// A contact read from something that is not a Hatband card: a vCard or
/// MECARD QR code (`parse`), or a photographed paper card (`PaperCardGuess`).
/// Values are what the source says, unescaped and decoded but never repaired
/// or normalized; nothing here is signed or verified. Each one still has to
/// pass `Normalize` and `FieldValidator` before it is shown as a field.
public struct ForeignContact: Sendable, Hashable {
    public var name: String?
    public var organization: String?
    public var title: String?
    public var pronouns: String?
    /// As written: `+1 (555) 123-4567`, `tel:+15551234567`, `555 1234`.
    public var phones: [String] = []
    public var emails: [String] = []
    public var urls: [String] = []
    public var note: String?

    public init() {}

    public var isEmpty: Bool {
        name == nil && organization == nil && title == nil && pronouns == nil
            && phones.isEmpty && emails.isEmpty && urls.isEmpty && note == nil
    }

    public enum Error: Swift.Error, Equatable, Sendable {
        /// Neither `BEGIN:VCARD` nor `MECARD:`.
        case notAContact
        /// Over `maxBytes` of UTF-8.
        case tooLarge(Int)
        /// A raw control other than tab, CR and LF. An encoded one (`=00` in
        /// quoted-printable, say) is decoded and left for `FieldValidator`.
        case controlCharacter
        case unsupportedVersion(String)
        /// Well formed, and nothing in it this type carries.
        case empty
    }

    /// More than any QR code holds (version 40 is 2,953 bytes), so a payload
    /// over it did not come off one.
    public static let maxBytes = 4096
    /// Phones, emails and URLs each keep at most this many, the first ones.
    public static let maxEntries = 8

    /// A vCard 2.1, 3.0 or 4.0, or a MECARD, as a QR code carries it.
    /// Leading whitespace and a BOM are skipped; the format is decided by the
    /// first line alone, in any ASCII case.
    public static func parse(_ payload: String) throws -> ForeignContact {
        let size = payload.utf8.count
        guard size <= maxBytes else { throw Error.tooLarge(size) }
        guard !payload.unicodeScalars.contains(where: isForbiddenControl) else { throw Error.controlCharacter }
        let text = Substring(payload).unicodeScalars.drop { $0.properties.isWhitespace || $0 == "\u{FEFF}" }
        let body = Substring(text)
        let contact: ForeignContact
        if body.starts(withScalars: "BEGIN:VCARD", caseInsensitive: true) {
            contact = try vCard(body)
        } else if body.starts(withScalars: "MECARD:", caseInsensitive: true) {
            contact = mecard(body.droppingPrefix("MECARD:", caseInsensitive: true))
        } else {
            throw Error.notAContact
        }
        guard !contact.isEmpty else { throw Error.empty }
        return contact
    }

    private static func isForbiddenControl(_ scalar: Unicode.Scalar) -> Bool {
        (scalar.value < 0x20 && scalar != "\t" && scalar != "\r" && scalar != "\n") || scalar.value == 0x7F
    }

    // MARK: Collecting

    private mutating func add(_ value: String, to list: WritableKeyPath<ForeignContact, [String]>) {
        guard self[keyPath: list].count < Self.maxEntries, let kept = Self.kept(value) else { return }
        self[keyPath: list].append(kept)
    }

    private mutating func set(_ value: String, _ field: WritableKeyPath<ForeignContact, String?>) {
        guard self[keyPath: field] == nil, let kept = Self.kept(value) else { return }
        self[keyPath: field] = kept
    }

    /// The value with blank ends trimmed, or nil when nothing is left.
    private static func kept(_ value: String) -> String? {
        let trimmed = value.trimmed()
        return trimmed.isEmpty ? nil : String(trimmed)
    }

    // MARK: vCard

    /// `VCard.parseBasic` reads only what Hatband writes; this reads what
    /// other apps write. Version 2.1 brings bare parameters (`TEL;CELL:`),
    /// `ENCODING=QUOTED-PRINTABLE` with `CHARSET=` and its soft line breaks;
    /// 3.0 and 4.0 bring backslash escapes and `TYPE=` lists. Lines unfold
    /// on a leading space or tab, as `parseBasic` unfolds them. Anything
    /// after the first `END:VCARD` is ignored, and a missing one is allowed.
    private static func vCard(_ text: Substring) throws -> ForeignContact {
        var contact = ForeignContact()
        var structuredName: [String]?
        var notes: [String] = []
        var roles: [String] = []
        for line in logicalLines(text).dropFirst() {
            guard case let (head, raw)? = VCard.splitProperty(line) else { continue }
            let params = head.unicodeScalars.split(separator: ";", omittingEmptySubsequences: false)
                .map { String($0).asciiUppercased() }
            var name = params[0]
            if let dot = name.unicodeScalars.lastIndex(of: ".") {
                name = String(name.unicodeScalars[name.unicodeScalars.index(after: dot)...])
            }
            if name == "END" { break }
            let parameters = Parameters(params.dropFirst())
            guard !parameters.isBinary else { continue }
            let value = parameters.decode(raw)
            switch name {
            case "VERSION":
                let version = String(value.trimmed())
                guard ["2.1", "3.0", "4.0"].contains(version) else { throw Error.unsupportedVersion(version) }
            case "FN": contact.set(VCard.unescape(value), \.name)
            case "N": if structuredName == nil { structuredName = VCard.splitComponents(value) }
            case "ORG": contact.set(VCard.splitComponents(value).first ?? "", \.organization)
            case "TITLE": contact.set(VCard.unescape(value), \.title)
            case "ROLE": roles.append(VCard.unescape(value))
            case "PRONOUNS", "X-PRONOUNS": contact.set(VCard.unescape(value), \.pronouns)
            case "TEL": contact.add(VCard.unescape(value), to: \.phones)
            case "EMAIL": contact.add(VCard.unescape(value), to: \.emails)
            case "URL": contact.add(VCard.unescape(value), to: \.urls)
            case "NOTE":
                if let note = kept(VCard.unescape(value)) { notes.append(note) }
            default: break
            }
        }
        if contact.name == nil, let parts = structuredName {
            // N is family;given;additional;prefix;suffix. Written the way a
            // card reads: prefix given additional family suffix.
            let order = [3, 1, 2, 0, 4].compactMap { parts.indices.contains($0) ? kept(parts[$0]) : nil }
            contact.set(order.joined(separator: " "), \.name)
        }
        if contact.title == nil, let role = roles.first { contact.set(role, \.title) }
        if !notes.isEmpty { contact.note = notes.joined(separator: "\n") }
        return contact
    }

    /// Physical lines on LF (a CR before it dropped), then unfolded: a line
    /// opening with a space or tab continues the one before, less that
    /// character; a quoted-printable line ending in `=` continues onto the
    /// next whole, the `=` being a soft break.
    private static func logicalLines(_ text: Substring) -> [String] {
        var logical: [String] = []
        var softBreak = false
        for raw in text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.last == "\r" ? raw.dropLast() : raw
            if softBreak, !logical.isEmpty {
                logical[logical.count - 1].unicodeScalars.removeLast()
                logical[logical.count - 1] += String(line)
            } else if let first = line.first, first == " " || first == "\t", !logical.isEmpty {
                logical[logical.count - 1] += String(line.dropFirst())
            } else if !line.isEmpty {
                logical.append(String(line))
            }
            let current = logical.last ?? ""
            softBreak = current.unicodeScalars.last == "=" && isQuotedPrintable(current)
        }
        return logical
    }

    private static func isQuotedPrintable(_ line: String) -> Bool {
        guard case let (head, _)? = VCard.splitProperty(line) else { return false }
        return Parameters(head.unicodeScalars.split(separator: ";").dropFirst().map { String($0).asciiUppercased() })
            .quotedPrintable
    }

    /// The parameters that change how a value is read.
    private struct Parameters {
        var quotedPrintable = false
        var isBinary = false
        var charset = "UTF-8"

        init(_ params: some Sequence<String>) {
            for param in params {
                let unquoted = String(param.unicodeScalars.filter { $0 != "\"" })
                let parts = unquoted.unicodeScalars.split(separator: "=", maxSplits: 1).map(String.init)
                let key = parts.count == 2 ? parts[0] : ""
                let value = parts.count == 2 ? parts[1] : unquoted
                switch (key, value) {
                case ("ENCODING", "QUOTED-PRINTABLE"), ("", "QUOTED-PRINTABLE"): quotedPrintable = true
                case ("ENCODING", "B"), ("ENCODING", "BASE64"), ("", "BASE64"): isBinary = true
                case ("CHARSET", let name): charset = name
                default: break
                }
            }
        }

        func decode(_ value: String) -> String {
            guard quotedPrintable else { return value }
            return Charset.decode(Self.quotedPrintableBytes(value), charset: charset)
        }

        /// RFC 2045 §6.7: `=XX` is a byte, anything else stands for its own
        /// UTF-8. A `=` that starts no pair is kept as written.
        static func quotedPrintableBytes(_ value: String) -> [UInt8] {
            let bytes = Array(value.utf8)
            var out: [UInt8] = []
            out.reserveCapacity(bytes.count)
            var index = 0
            while index < bytes.count {
                if bytes[index] == UInt8(ascii: "="), index + 2 < bytes.count,
                   let high = hexValue(bytes[index + 1]), let low = hexValue(bytes[index + 2]) {
                    out.append(high << 4 | low)
                    index += 3
                } else {
                    out.append(bytes[index])
                    index += 1
                }
            }
            return out
        }

        private static func hexValue(_ b: UInt8) -> UInt8? {
            switch b {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): return b - UInt8(ascii: "0")
            case UInt8(ascii: "A")...UInt8(ascii: "F"): return b - UInt8(ascii: "A") + 10
            case UInt8(ascii: "a")...UInt8(ascii: "f"): return b - UInt8(ascii: "a") + 10
            default: return nil
            }
        }
    }

    // MARK: MECARD

    /// NTT Docomo's MECARD, as ZXing and most phones write it:
    /// `MECARD:N:Bloom,Leopold;TEL:+353…;EMAIL:…;;`. Fields end at an
    /// unescaped `;`, the key at the first `:`; `\;`, `\:`, `\,` and `\\`
    /// stand for themselves. `N` is `family,given`.
    private static func mecard(_ text: Substring) -> ForeignContact {
        var contact = ForeignContact()
        var notes: [String] = []
        for (key, value, parts) in mecardEntries(text) {
            switch key {
            case "N":
                let order = parts.count > 1 ? [parts[1], parts[0]] + parts.dropFirst(2) : parts
                contact.set(order.compactMap(kept).joined(separator: " "), \.name)
            case "ORG": contact.set(value, \.organization)
            case "TITLE": contact.set(value, \.title)
            case "TEL", "TEL-AV": contact.add(value, to: \.phones)
            case "EMAIL": contact.add(value, to: \.emails)
            case "URL": contact.add(value, to: \.urls)
            case "NOTE", "MEMO":
                if let note = kept(value) { notes.append(note) }
            default: break
            }
        }
        if !notes.isEmpty { contact.note = notes.joined(separator: "\n") }
        return contact
    }

    /// Each field as its key (ASCII uppercased), its unescaped value, and
    /// that value split at unescaped commas, which only `N` reads.
    private static func mecardEntries(_ text: Substring) -> [(key: String, value: String, parts: [String])] {
        var entries: [(key: String, value: String, parts: [String])] = []
        var key = ""
        var value = ""
        var parts: [String] = []
        var part = ""
        var inValue = false
        var escaped = false
        func finish() {
            if inValue {
                parts.append(part)
                entries.append((key.asciiUppercased(), value, parts))
            }
            key = ""
            value = ""
            parts = []
            part = ""
            inValue = false
        }
        for scalar in text.unicodeScalars {
            if escaped {
                escaped = false
                if inValue {
                    value.unicodeScalars.append(scalar)
                    part.unicodeScalars.append(scalar)
                } else {
                    key.unicodeScalars.append(scalar)
                }
                continue
            }
            switch scalar {
            case "\\":
                escaped = true
            case ";":
                finish()
            case ":" where !inValue:
                inValue = true
            case "," where inValue:
                value.unicodeScalars.append(scalar)
                parts.append(part)
                part = ""
            default:
                if inValue {
                    value.unicodeScalars.append(scalar)
                    part.unicodeScalars.append(scalar)
                } else {
                    key.unicodeScalars.append(scalar)
                }
            }
        }
        finish()
        return entries
    }
}

/// The character sets a vCard 2.1 `CHARSET=` names in practice. Anything
/// else is read as UTF-8, which is also the default; invalid UTF-8 becomes
/// U+FFFD rather than an error, so one bad byte costs one character.
enum Charset {
    static func decode(_ bytes: [UInt8], charset: String) -> String {
        switch charset.asciiUppercased() {
        case "ISO-8859-1", "ISO8859-1", "LATIN1", "LATIN-1":
            return String(String.UnicodeScalarView(bytes.map { Unicode.Scalar($0) }))
        case "WINDOWS-1252", "CP1252":
            return String(String.UnicodeScalarView(bytes.map(windows1252)))
        case "US-ASCII", "ASCII":
            return String(String.UnicodeScalarView(bytes.map { $0 < 0x80 ? Unicode.Scalar($0) : "\u{FFFD}" }))
        default:
            return String(decoding: bytes, as: UTF8.self)
        }
    }

    /// Windows-1252 is Latin-1 but for 0x80–0x9F, which hold punctuation
    /// where Latin-1 has C1 controls. The five holes become U+FFFD.
    private static func windows1252(_ byte: UInt8) -> Unicode.Scalar {
        guard (0x80...0x9F).contains(byte) else { return Unicode.Scalar(byte) }
        let table: [UInt32] = [
            0x20AC, 0xFFFD, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0xFFFD, 0x017D, 0xFFFD,
            0xFFFD, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0xFFFD, 0x017E, 0x0178,
        ]
        return Unicode.Scalar(table[Int(byte - 0x80)]) ?? "\u{FFFD}"
    }
}
