/// The HB1 wire forms: a URL whose fragment is a format tag plus Base32 of the
/// card's CBOR, and a file that is the CBOR behind a four-byte magic.
public enum HB1 {
    public static let host = "hatband.link"
    public static let urlPrefix = "https://\(host)/#"
    /// Not a Base32 character, so the fragment is self-describing. Only
    /// `0`, `1`, `8` and `9` are outside the alphabet; those are the tags.
    public static let formatTag: Character = "1"
    static let possibleTags: Set<Character> = ["0", "1", "8", "9"]
    public static let fileMagic: [UInt8] = [0x48, 0x42, 0x31, 0x00]
    public static let fileExtension = "hatband"

    public enum Error: Swift.Error, Equatable, Sendable {
        case notHatband
        case unsupportedFormat(Character)
        case badMagic
        case tooLarge(Int)
    }

    /// The `minReader` (key 22) this reader satisfies. A card asking for more
    /// decodes, so a scanner still knows it found a Hatband card, and is then
    /// refused where it would be reviewed: `Card.needsNewerReader`. Raised only
    /// when a card can carry something an older reader would get wrong; a new
    /// key alone never needs it, since readers carry unknown keys through.
    public static let readerVersion: UInt8 = 1

    /// Hard ceiling on any form, in CBOR bytes. Tiers are checked elsewhere.
    public static let maxBytes = 32_768

    /// The longest Base32 body a fragment may carry, `ceil(maxBytes * 8 / 5)`.
    /// The JavaScript reader has always refused on this before decoding;
    /// `decode(url:)` decoded the whole fragment first, so a 10 MB universal
    /// link allocated about 6 MB before `maxBytes` could refuse it.
    public static let maxFragmentCharacters = (maxBytes * 8 + 4) / 5

    public static func url(for card: Card) -> String {
        urlPrefix + String(formatTag) + Base32.encode(card.cbor.encoded)
    }

    public static func fileBytes(for card: Card) -> [UInt8] {
        fileMagic + card.cbor.encoded
    }

    /// Accepts the full URL (any case in scheme and host), the bare fragment
    /// after `#`, or the fragment with a leading `#`.
    public static func decode(url text: String) throws -> Card {
        var s = Substring(text.trimmingWhitespace())
        if s.first == "#" {
            s = s.dropFirst()
        } else if let hash = s.firstIndex(of: "#") {
            let head = s[..<hash].lowercased()
            guard head == urlPrefix.dropLast() else { throw Error.notHatband }
            s = s[s.index(after: hash)...]
        }
        guard let tag = s.first, possibleTags.contains(tag) else { throw Error.notHatband }
        guard tag == formatTag else { throw Error.unsupportedFormat(tag) }
        let encoded = s.dropFirst()
        // Unicode scalars less the trailing padding, as the site counts: a
        // `Character` count let a combining mark hide a scalar from the
        // ceiling, and counting `=` refused a padded card the page reads.
        var length = encoded.unicodeScalars.count
        for scalar in encoded.unicodeScalars.reversed() {
            guard scalar == "=" else { break }
            length -= 1
        }
        guard length <= maxFragmentCharacters else {
            throw Error.tooLarge(length * 5 / 8)
        }
        let body: [UInt8]
        do {
            body = try Base32.decode(encoded)
        } catch {
            throw Error.notHatband
        }
        return try decode(cbor: body)
    }

    public static func decode(file bytes: [UInt8]) throws -> Card {
        guard bytes.starts(with: fileMagic) else { throw Error.badMagic }
        return try decode(cbor: Array(bytes.dropFirst(fileMagic.count)))
    }

    public static func decode(cbor bytes: [UInt8]) throws -> Card {
        guard bytes.count <= maxBytes else { throw Error.tooLarge(bytes.count) }
        return try Card(cbor: CBOR.decode(bytes))
    }

    /// Size of the card's CBOR, the number every budget is measured in.
    public static func encodedSize(of card: Card) -> Int {
        card.cbor.encoded.count
    }
}

private extension String {
    func trimmingWhitespace() -> Substring {
        var s = Substring(self)
        while let f = s.first, f.isWhitespace { s = s.dropFirst() }
        while let l = s.last, l.isWhitespace { s = s.dropLast() }
        return s
    }
}
