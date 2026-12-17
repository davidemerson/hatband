/// Which line of a photographed business card is the name, the title, the
/// company, and which tokens are phones, emails and URLs. Text recognition
/// happens elsewhere (Vision, on the device); this takes its lines and
/// guesses. Every guess is a candidate with a confidence, best first, so the
/// review can offer the next one when the first is wrong. Nothing here is
/// verified, and every value still goes through `Normalize` and
/// `FieldValidator`.
///
/// Heuristics only, written out rather than learned: an `@` with a dotted
/// host is an email; a scheme, a `www.` or a known suffix is a URL; seven to
/// fifteen digits in phone punctuation are a phone; a company suffix or the
/// email's domain names the company; a title word names the title; and the
/// name is the tallest short line of capitalised words that is none of those.
public struct PaperCardGuess: Sendable, Hashable {
    /// One recognised line, top to bottom. `height` is the text's height in
    /// any unit the recognizer uses, the same for every line; it is compared,
    /// never read as points.
    public struct Line: Sendable, Hashable {
        public var text: String
        public var height: Double?

        public init(_ text: String, height: Double? = nil) {
            self.text = text
            self.height = height
        }
    }

    public struct Candidate: Sendable, Hashable {
        public var value: String
        /// 0 to 1. Comparable within a field; not a probability.
        public var confidence: Double
        /// Index into the lines that were kept (see `maxLines`).
        public var line: Int
    }

    public var names: [Candidate] = []
    public var titles: [Candidate] = []
    public var companies: [Candidate] = []
    public var phones: [Candidate] = []
    public var emails: [Candidate] = []
    public var urls: [Candidate] = []

    /// Lines past this many are ignored, and each line is cut at
    /// `maxLineScalars`: a card holds a dozen lines, and a recognizer pointed
    /// at a page of text should not cost a second.
    public static let maxLines = 40
    public static let maxLineScalars = 160

    /// The best candidate of each kind, every phone, email and URL found
    /// (up to `ForeignContact.maxEntries`), as the contact a QR code would
    /// have given.
    public var contact: ForeignContact {
        var contact = ForeignContact()
        contact.name = names.first?.value
        contact.title = titles.first?.value
        contact.organization = companies.first?.value
        contact.phones = Array(phones.map(\.value).prefix(ForeignContact.maxEntries))
        contact.emails = Array(emails.map(\.value).prefix(ForeignContact.maxEntries))
        contact.urls = Array(urls.map(\.value).prefix(ForeignContact.maxEntries))
        return contact
    }

    public init(lines input: [Line]) {
        let lines: [Line] = input.prefix(Self.maxLines).map { line in
            let cut = String(String.UnicodeScalarView(line.text.unicodeScalars.prefix(Self.maxLineScalars)))
            let height = line.height.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            return Line(String(cut.trimmed()), height: height)
        }
        let tallest = lines.compactMap(\.height).max()

        // Pass 1: the tokens with a shape of their own. A line that is mostly
        // those is contact detail, not a name, title or company.
        var detailLines = Set<Int>()
        for (index, line) in lines.enumerated() where !line.text.isEmpty {
            var claimed = 0
            for token in Self.tokens(line.text) {
                if let email = Self.email(token) {
                    Self.append(&emails, email, 0.95, index)
                    claimed += token.unicodeScalars.count
                } else if let url = Self.url(token) {
                    Self.append(&urls, url.value, url.confidence, index)
                    claimed += token.unicodeScalars.count
                }
            }
            for phone in Self.phones(in: line.text) {
                Self.append(&phones, phone.value, phone.confidence, index)
                claimed += phone.value.unicodeScalars.count
            }
            let letters = line.text.unicodeScalars.filter { $0.properties.isAlphabetic }.count
            if claimed > 0, claimed * 2 >= line.text.unicodeScalars.count || letters < 4 + claimed / 2 {
                detailLines.insert(index)
            }
        }
        let domainWords = Set(emails.compactMap { Self.organizationWord(ofEmail: $0.value) }
            + urls.compactMap { Self.organizationWord(ofURL: $0.value) })
        let localParts = emails.map { Self.lettersOnly(String($0.value.unicodeScalars.prefix { $0 != "@" })) }

        // Pass 2: the remaining lines, judged by their words.
        for (index, line) in lines.enumerated() where !line.text.isEmpty && !detailLines.contains(index) {
            let text = line.text
            let words = Self.words(text)
            let squashed = Self.lettersOnly(text)
            let relative = tallest.flatMap { tallest in line.height.map { $0 / tallest } }
            let early = max(0, 0.1 - Double(index) * 0.02)

            if Self.hasCompanySuffix(words) {
                Self.append(&companies, text, 0.8, index)
            } else if !squashed.isEmpty, domainWords.contains(where: { squashed.hasPrefix($0) || $0.hasPrefix(squashed) }),
                      squashed.unicodeScalars.count >= 3 {
                Self.append(&companies, text, 0.75, index)
            }
            if Self.hasTitleWord(words) {
                Self.append(&titles, text, 0.75, index)
                continue
            }
            if Self.looksLikeName(words, text: text) {
                var score = 0.4 + early
                if let relative { score += relative >= 0.95 ? 0.3 : relative >= 0.75 ? 0.15 : 0 }
                let lowered = words.map(Self.lettersOnly)
                if localParts.contains(where: { local in
                    lowered.filter { $0.unicodeScalars.count > 1 }.contains { local.contains($0) }
                        || (lowered.count >= 2 && local == String(lowered[0].unicodeScalars.prefix(1)) + lowered[lowered.count - 1])
                }) {
                    score += 0.2
                }
                if Self.hasCompanySuffix(words) || domainWords.contains(squashed) { score -= 0.3 }
                Self.append(&names, text, min(score, 0.95), index)
            } else if !Self.hasCompanySuffix(words), text.unicodeScalars.contains(where: { $0.properties.isAlphabetic }),
                      !text.unicodeScalars.contains(where: { $0.isDigit }) {
                // Text that is no name and no title: often the company, set in
                // its own type. A weak guess the review can overrule.
                var score = 0.25
                if let relative, relative >= 0.95 { score += 0.15 }
                Self.append(&companies, text, score, index)
            }
        }
        for list in [\PaperCardGuess.names, \.titles, \.companies, \.phones, \.emails, \.urls] as [WritableKeyPath<PaperCardGuess, [Candidate]>] {
            self[keyPath: list].sort { $0.confidence != $1.confidence ? $0.confidence > $1.confidence : $0.line < $1.line }
        }
    }

    // MARK: Candidates

    /// Keeps the higher confidence when the same value turns up twice.
    private static func append(_ list: inout [Candidate], _ value: String, _ confidence: Double, _ line: Int) {
        if let existing = list.firstIndex(where: { $0.value == value }) {
            list[existing].confidence = max(list[existing].confidence, confidence)
            return
        }
        list.append(Candidate(value: value, confidence: confidence, line: line))
    }

    // MARK: Tokens

    /// Whitespace-separated, with a leading label (`e:`, `Email:`, `web:`)
    /// and trailing punctuation removed.
    private static func tokens(_ text: String) -> [String] {
        text.unicodeScalars.split(whereSeparator: { $0.properties.isWhitespace || $0 == "|" || $0 == "•" || $0 == "·" })
            .map { token -> String in
                var scalars = Substring(String(String.UnicodeScalarView(token))).unicodeScalars[...]
                if let colon = scalars.firstIndex(of: ":"), colon != scalars.startIndex {
                    let label = String(String.UnicodeScalarView(scalars[..<colon])).asciiLowercased()
                    if labels.contains(label) { scalars = scalars[scalars.index(after: colon)...] }
                }
                while let last = scalars.last, trailingPunctuation.contains(last) { scalars = scalars.dropLast() }
                while let first = scalars.first, leadingPunctuation.contains(first) { scalars = scalars.dropFirst() }
                return String(String.UnicodeScalarView(scalars))
            }
            .filter { !$0.isEmpty }
    }

    private static let labels: Set<String> = ["e", "email", "e-mail", "mail", "w", "web", "www", "site", "url"]
    private static let trailingPunctuation: Set<Unicode.Scalar> = [".", ",", ";", ":", ")", "]", ">", "\"", "'"]
    private static let leadingPunctuation: Set<Unicode.Scalar> = ["(", "[", "<", "\"", "'"]

    /// `local@host.tld`, ASCII, one `@`, a dotted host whose last label is
    /// letters. A `mailto:` prefix is dropped.
    private static func email(_ token: String) -> String? {
        let text = String(Substring(token).droppingPrefix("mailto:", caseInsensitive: true))
        let scalars = text.unicodeScalars
        guard scalars.allSatisfy(\.isASCII), scalars.filter({ $0 == "@" }).count == 1,
              let at = scalars.firstIndex(of: "@"), at != scalars.startIndex
        else { return nil }
        let local = scalars[..<at]
        let host = String(String.UnicodeScalarView(scalars[scalars.index(after: at)...]))
        guard local.allSatisfy({ $0.isASCIIAlphanumeric || "!#$%&'*+-/=?^_`{|}~.".unicodeScalars.contains($0) }),
              isHost(host)
        else { return nil }
        return text
    }

    /// With a scheme or `www.`, likely; a bare `name.tld[/path]` whose suffix
    /// is a common one, less so. Never something with an `@`.
    private static func url(_ token: String) -> (value: String, confidence: Double)? {
        guard !token.unicodeScalars.contains("@"), token.unicodeScalars.allSatisfy({ $0.isASCII && !$0.isControl }) else { return nil }
        let lowered = token.asciiLowercased()
        if lowered.hasPrefix("https://") || lowered.hasPrefix("http://") {
            let rest = token.unicodeScalars.drop { $0 != "/" }.drop { $0 == "/" }
            return isHost(host(of: String(String.UnicodeScalarView(rest)))) ? (token, 0.9) : nil
        }
        let host = host(of: token)
        guard isHost(host) else { return nil }
        if lowered.hasPrefix("www.") { return (token, 0.85) }
        let tld = String(host.unicodeScalars.split(separator: ".").last.map { String.UnicodeScalarView($0) } ?? .init()).asciiLowercased()
        return commonSuffixes.contains(tld) ? (token, 0.6) : nil
    }

    private static let commonSuffixes: Set<String> = [
        "com", "org", "net", "io", "co", "ai", "app", "dev", "info", "biz", "me", "us", "uk", "ie", "de", "fr", "nl",
        "eu", "ca", "au", "nz", "jp", "es", "it", "se", "no", "dk", "fi", "ch", "at", "be", "pl", "in", "studio", "design",
    ]

    private static func host(of text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.prefix { $0 != "/" && $0 != "?" && $0 != "#" && $0 != ":" }))
    }

    /// Two or more labels of ASCII letters, digits and hyphens, the last all
    /// letters and at least two of them.
    private static func isHost(_ host: String) -> Bool {
        let labels = host.unicodeScalars.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, host.unicodeScalars.count <= 253 else { return false }
        for label in labels {
            guard (1...63).contains(label.count), label.first != "-", label.last != "-",
                  label.allSatisfy({ $0.isASCIIAlphanumeric || $0 == "-" })
            else { return false }
        }
        return labels.last.map { $0.count >= 2 && $0.allSatisfy(\.isASCIILetter) } ?? false
    }

    /// Runs of digits in phone punctuation: an optional leading `+`, then
    /// digits, spaces, `-`, `.`, `/` and brackets, holding 7 to 15 digits. A
    /// `Fax` or `F` label just before it lowers the confidence; a `+`, or a
    /// `T`, `Tel`, `Phone`, `M`, `Mobile` or `Cell` label, raises it.
    private static func phones(in text: String) -> [(value: String, confidence: Double)] {
        let scalars = Array(text.unicodeScalars)
        var out: [(value: String, confidence: Double)] = []
        var index = 0
        while index < scalars.count {
            guard scalars[index] == "+" || scalars[index] == "(" || scalars[index].isASCIIDigit else {
                index += 1
                continue
            }
            // Digits glued to a letter before them are part of a word or a code.
            if index > 0, scalars[index - 1].properties.isAlphabetic {
                index += 1
                continue
            }
            var end = index
            var digits = 0
            while end < scalars.count {
                let s = scalars[end]
                if s.isASCIIDigit {
                    digits += 1
                } else if s == "+" {
                    guard end == index else { break }
                } else if !(s == " " || s == "-" || s == "." || s == "/" || s == "(" || s == ")" || s == "\u{2011}" || s == "\u{2013}") {
                    break
                }
                end += 1
            }
            var run = scalars[index..<end]
            while let last = run.last, !last.isASCIIDigit, last != ")" { run = run.dropLast() }
            let label = String(String.UnicodeScalarView(scalars[..<index])).asciiLowercased()
                .unicodeScalars.split(whereSeparator: { !$0.isASCIILetter }).last.map { String(String.UnicodeScalarView($0)) } ?? ""
            if (7...15).contains(digits), !(end < scalars.count && scalars[end].properties.isAlphabetic),
               !notPhoneLabels.contains(label), !isDate(run) {
                let value = String(String.UnicodeScalarView(run))
                var confidence = 0.7
                if run.first == "+" { confidence = 0.9 }
                if ["t", "tel", "phone", "ph", "m", "mob", "mobile", "cell", "c", "direct", "office", "o"].contains(label) {
                    confidence = max(confidence, 0.85)
                }
                if ["f", "fax"].contains(label) { confidence = 0.3 }
                out.append((value, confidence))
                index = end
            } else {
                index = max(end, index + 1)
            }
        }
        return out
    }

    /// Labels whose number is something else: a book, a tax or bank
    /// reference, a founding year.
    private static let notPhoneLabels: Set<String> = [
        "isbn", "issn", "vat", "iban", "bic", "swift", "reg", "registered", "no", "ref", "acct", "account", "sort", "est", "since",
        "ein", "abn", "cro", "company", "license", "licence",
    ]

    /// `2026-06-16`, `16/06/2026`, `16.06.2026`: digit groups of 4-2-2 or
    /// 2-2-4 joined by one kind of separator that is not a space.
    private static func isDate(_ run: ArraySlice<Unicode.Scalar>) -> Bool {
        let separators = Set(run.filter { !$0.isASCIIDigit })
        guard separators.count == 1, let separator = separators.first, separator != " " else { return false }
        let groups = run.split(separator: separator).map(\.count)
        return groups == [4, 2, 2] || groups == [2, 2, 4]
    }

    // MARK: Words

    private static func words(_ text: String) -> [String] {
        text.unicodeScalars.split(whereSeparator: { $0.properties.isWhitespace || $0 == "," || $0 == "|" })
            .map { String(String.UnicodeScalarView($0)) }
    }

    /// Letters only, ASCII-lowercased: what an email's local part or a
    /// domain can be compared with.
    private static func lettersOnly(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter(\.properties.isAlphabetic).map(\.asciiLowercased))).lowercased()
    }

    /// `bloom` from `henry@bloom-brothers.ie` or `www.bloom.ie`, ignoring
    /// the hosts everybody uses.
    private static func organizationWord(ofEmail email: String) -> String? {
        guard let at = email.unicodeScalars.lastIndex(of: "@") else { return nil }
        return organizationWord(ofHost: String(String.UnicodeScalarView(email.unicodeScalars[email.unicodeScalars.index(after: at)...])))
    }

    private static func organizationWord(ofURL url: String) -> String? {
        var text = Substring(url)
        for prefix in ["https://", "http://"] { text = text.droppingPrefix(prefix, caseInsensitive: true) }
        return organizationWord(ofHost: host(of: String(text)))
    }

    private static func organizationWord(ofHost host: String) -> String? {
        let labels = host.asciiLowercased().unicodeScalars.split(separator: ".").map { String(String.UnicodeScalarView($0)) }
            .filter { $0 != "www" && $0 != "mail" }
        guard labels.count >= 2 else { return nil }
        let word = lettersOnly(labels[labels.count - 2])
        guard word.unicodeScalars.count >= 3, !personalMailHosts.contains(word) else { return nil }
        return word
    }

    private static let personalMailHosts: Set<String> = [
        "gmail", "googlemail", "outlook", "hotmail", "live", "yahoo", "icloud", "protonmail", "proton", "aol", "gmx", "fastmail",
    ]

    private static func hasCompanySuffix(_ words: [String]) -> Bool {
        words.contains { companySuffixes.contains(lettersOnly($0)) }
    }

    private static let companySuffixes: Set<String> = [
        "inc", "llc", "llp", "ltd", "limited", "gmbh", "ag", "sa", "sarl", "srl", "bv", "nv", "plc", "corp", "corporation",
        "co", "company", "group", "holdings", "partners", "associates", "studio", "studios", "labs", "lab", "ventures",
        "consulting", "solutions", "technologies", "systems", "agency", "foundation", "university", "institute", "teo", "dac",
    ]

    private static func hasTitleWord(_ words: [String]) -> Bool {
        let lowered = words.map(lettersOnly)
        if lowered.contains(where: { titleWords.contains($0) }) { return true }
        // Acronyms in capitals: CEO, CTO, VP, SVP.
        return words.contains { titleAcronyms.contains(String(String.UnicodeScalarView($0.unicodeScalars.filter(\.isASCIILetter)))) }
    }

    private static let titleWords: Set<String> = [
        "founder", "cofounder", "president", "director", "manager", "engineer", "designer", "developer", "consultant",
        "partner", "head", "officer", "lead", "architect", "analyst", "specialist", "coordinator", "assistant", "associate",
        "chief", "owner", "principal", "attorney", "counsel", "solicitor", "barrister", "professor", "lecturer", "editor",
        "producer", "advisor", "adviser", "administrator", "executive", "representative", "sales", "marketing",
        "accountant", "chair", "chairman", "chairwoman", "chairperson", "secretary", "treasurer", "scientist",
        "researcher", "nurse", "physician", "surgeon", "dentist", "photographer", "writer", "journalist", "artist",
        "agent", "broker", "realtor", "canvasser", "technician", "supervisor", "intern", "trainee", "member", "fellow",
    ]

    private static let titleAcronyms: Set<String> = [
        "CEO", "CTO", "CFO", "COO", "CIO", "CISO", "CMO", "CPO", "CRO", "VP", "SVP", "EVP", "GM", "MD", "PhD", "RN",
    ]

    /// Two to four words, no digits and no `@`, under 40 scalars, each word
    /// starting with an uppercase letter or a letter with no case (a script
    /// without capitals), and not all of them company or title words.
    private static func looksLikeName(_ words: [String], text: String) -> Bool {
        guard (2...4).contains(words.count), text.unicodeScalars.count <= 40,
              !text.unicodeScalars.contains(where: { $0.isDigit || $0 == "@" || $0 == "/" || $0 == ":" })
        else { return false }
        return words.allSatisfy { word in
            guard let first = word.unicodeScalars.first(where: { $0.properties.isAlphabetic }) else { return false }
            let properties = first.properties
            return properties.isUppercase || !(properties.isLowercase || properties.changesWhenUppercased)
                || nameParticles.contains(word.asciiLowercased())
        }
    }

    /// Lowercase words that still belong to a name: `van`, `de`, `da`.
    private static let nameParticles: Set<String> = ["van", "von", "de", "der", "den", "da", "di", "du", "la", "le", "del", "bin", "ibn", "al"]
}
