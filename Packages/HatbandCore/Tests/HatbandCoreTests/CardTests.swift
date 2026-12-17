import Testing
@testable import HatbandCore

private let personaID: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8]

private func fullCard() -> Card {
    var card = Card(personaID: personaID, issuedDay: 2438)
    card.name = "Leopold Bloom"
    card.company = "Freeman's Journal"
    card.phone = "+353871234567"
    card.email = "henry.flower@example.ie"
    card.website = Website(address: "nnix.com/~bloom", insecure: true)
    card.github = "lbloom"
    card.linkedin = "leopold-bloom"
    card.mastodon = "bloom@merveilles.town"
    card.signal = .username([UInt8](repeating: 7, count: 48))
    card.calendly = "bloom/coffee"
    card.ssh = SSHKeyField(kind: 1, bytes: [UInt8](repeating: 9, count: 32))
    card.gpgFingerprint = [UInt8](repeating: 0xab, count: 20)
    card.custom = [CustomField(label: "Pub", value: "Davy Byrne's", kind: .text),
                   CustomField(label: "Matrix", value: "@bloom:example.ie", kind: .url)]
    card.publicKey = [UInt8](repeating: 2, count: 32)
    card.signature = [UInt8](repeating: 3, count: 64)
    card.color = 4
    card.seq = 12
    card.minReader = 1
    card.photo = [0xff, 0xd8, 0xff, 0xe0]
    card.gpgKey = [0x98, 0x33, 0x04]
    return card
}

@Test func roundTripsEveryField() throws {
    let card = fullCard()
    let decoded = try Card(cbor: CBOR.decode(card.cbor.encoded))
    #expect(decoded == card)
    #expect(decoded.website?.insecure == true)
    #expect(!decoded.flags.contains(.insecureWebsite), "the bit lives in Website.insecure")
    #expect(card.cbor[FieldKey.flags.rawValue]?.unsignedValue == CardFlags.insecureWebsite.rawValue)
}

@Test func minimalCardIsTiny() throws {
    let card = Card(personaID: personaID, issuedDay: 0)
    let bytes = card.cbor.encoded
    // a2 10 48 <8 bytes> 11 00
    #expect(bytes.count == 13)
    #expect(try Card(cbor: CBOR.decode(bytes)) == card)
}

@Test func defaultsAreOmitted() {
    var card = Card(personaID: personaID, issuedDay: 1)
    #expect(card.cbor[FieldKey.flags.rawValue] == nil)
    #expect(card.cbor[FieldKey.color.rawValue] == nil)
    #expect(card.cbor[FieldKey.seq.rawValue] == nil)
    card.color = 1
    card.seq = 1
    card.flags.insert(.compact)
    #expect(card.cbor[FieldKey.flags.rawValue] == 1)
    #expect(card.cbor[FieldKey.color.rawValue] == 1)
    #expect(card.cbor[FieldKey.seq.rawValue] == 1)
}

@Test func ignoresUnknownKeysAndFlagBits() throws {
    var map = fullCard().cbor.mapValue!
    map[99] = "future"
    map[.unsigned(FieldKey.flags.rawValue)] = .unsigned(1 << 40 | 1)
    let decoded = try Card(cbor: .map(map))
    #expect(decoded.name == "Leopold Bloom")
    #expect(decoded.flags.contains(.compact))
    #expect(decoded.flags.rawValue & (1 << 40) != 0)
    #expect(decoded.unknown == [99: "future"])
}

/// Unknown entries ride through a decode and re-encode untouched, so the
/// canonical bytes, and any signature over them, survive a reader that
/// predates the key.
@Test func unknownKeysSurviveRoundTrip() throws {
    var map = fullCard().cbor.mapValue!
    map[27] = .bytes([1, 2, 3])
    map["x-vendor"] = ["a", 1]
    let bytes = CBOR.map(map).encoded
    let decoded = try Card(cbor: CBOR.decode(bytes))
    #expect(decoded.cbor.encoded == bytes)
    #expect(decoded.unknown.count == 2)
    var stripped = decoded
    stripped.unknown = [:]
    #expect(stripped.cbor.encoded != bytes)
    #expect(stripped == fullCard())
}

@Test(arguments: [
    (FieldKey.name, CBOR.unsigned(1), CardError.wrongType(.name)),
    (.personaID, .bytes([1, 2, 3]), .wrongLength(.personaID, expected: [8], actual: 3)),
    (.publicKey, .bytes([UInt8](repeating: 0, count: 31)), .wrongLength(.publicKey, expected: [32], actual: 31)),
    (.signature, .bytes([UInt8](repeating: 0, count: 65)), .wrongLength(.signature, expected: [64], actual: 65)),
    (.keyFingerprint, .bytes([1]), .wrongLength(.keyFingerprint, expected: [8], actual: 1)),
    (.gpgFingerprint, .bytes([UInt8](repeating: 0, count: 21)), .wrongLength(.gpgFingerprint, expected: [20, 32], actual: 21)),
    (.signal, .bytes([1, 2]), .wrongLength(.signal, expected: [48], actual: 2)),
    (.signal, .unsigned(5), .wrongType(.signal)),
    (.ssh, .bytes([1]), .wrongLength(.ssh, expected: [2], actual: 1)),
    (.custom, .array([["only-label"]]), .badCustomField),
    (.custom, .array([["l", "v", 9]]), .badCustomField),
    (.custom, .text("x"), .wrongType(.custom)),
    (.issuedDay, .unsigned(UInt64(UInt32.max) + 1), .outOfRange(.issuedDay)),
    (.color, .unsigned(256), .outOfRange(.color)),
    (.issuedDay, .negative(0), .wrongType(.issuedDay)),
])
func rejectsWrongShapes(key: FieldKey, value: CBOR, error: CardError) {
    var map = fullCard().cbor.mapValue!
    map[.unsigned(key.rawValue)] = value
    #expect(throws: error) { try Card(cbor: .map(map)) }
}

@Test func requiresIdentityAndDate() {
    #expect(throws: CardError.missing(.personaID)) { try Card(cbor: [17: 5]) }
    #expect(throws: CardError.missing(.issuedDay)) { try Card(cbor: [16: .bytes(personaID)]) }
    #expect(throws: CardError.notAMap) { try Card(cbor: [1, 2]) }
}

@Test func signingBytesExcludeSignature() {
    let card = fullCard()
    let signing = card.signingBytes
    #expect(!signing.isEmpty)
    var unsigned = card
    unsigned.signature = nil
    #expect(signing == unsigned.cbor.encoded)
    #expect(signing != card.cbor.encoded)
    let resigned = unsigned.withSignature([UInt8](repeating: 3, count: 64), publicKey: card.publicKey!)
    #expect(resigned == card)
}

/// The invariant `site/test/review-codec.test.mjs` states for the JavaScript
/// decoder and Swift had no equivalent of: any map `Card(cbor:)` accepts
/// re-encodes to exactly the input. It failed for three legal shapes, and
/// because `signingBytes` is built from the re-encode, a card the site verified
/// happily verified here as forged — and `Merge.apply` would have stored bytes
/// other than the ones that arrived, leaving that person unverified for good.
@Test func everyAcceptedMapReEncodesToItself() throws {
    let id = CBOR.bytes(personaID)
    func card(_ extra: [UInt64: CBOR]) -> CBOR {
        var map: [CBOR: CBOR] = [.unsigned(16): id, .unsigned(17): .unsigned(2438)]
        for (key, value) in extra { map[.unsigned(key)] = value }
        return .map(map)
    }
    let shapes: [(String, CBOR)] = [
        ("nothing but the required keys", card([:])),
        ("flag bit 3 with a website", card([0: .unsigned(9), 5: .text("nnix.com")])),
        ("one custom field", card([13: .array([.array([.text("Pub"), .text("Davy Byrne's"), .unsigned(0)])])])),
        // Legal deterministic CBOR: RFC 8949 constrains how a value is encoded,
        // not whether a key carrying a default may be present.
        ("flags written as zero", card([0: .unsigned(0)])),
        ("colour written as zero", card([18: .unsigned(0)])),
        ("seq written as zero", card([21: .unsigned(0)])),
        ("all three written as zero", card([0: .unsigned(0), 18: .unsigned(0), 21: .unsigned(0)])),
        ("defaults beside real values", card([0: .unsigned(0), 18: .unsigned(4), 21: .unsigned(0)])),
        ("an unknown key as well", card([21: .unsigned(0), 99: .text("later")])),
    ]
    for (name, original) in shapes {
        let decoded = try Card(cbor: original)
        #expect(decoded.cbor.encoded == original.encoded, "\(name) did not survive the round trip")
        #expect(try Card(cbor: CBOR.decode(decoded.cbor.encoded)) == decoded, "\(name) is not stable")
    }
}

/// The two shapes that could not be made to round-trip, refused instead. Bit 3
/// is the website's, so beside another flag and with no key 5 it came back as
/// `0: 1`; an empty custom array came back as no key 13 at all. Either way the
/// bytes Swift verified were not the bytes that arrived, while the site, which
/// verifies the map as received, accepted the same card -- one signature, two
/// encodings. Both decoders refuse, by the same name (`spec/vectors/invalid.json`).
@Test func shapesTheEncoderNeverWritesAreRefused() {
    let id = CBOR.bytes(personaID)
    func card(_ extra: [UInt64: CBOR]) -> CBOR {
        var map: [CBOR: CBOR] = [.unsigned(16): id, .unsigned(17): .unsigned(2438)]
        for (key, value) in extra { map[.unsigned(key)] = value }
        return .map(map)
    }
    let shapes: [(CBOR, FieldKey)] = [
        (card([0: .unsigned(9)]), .flags),
        (card([0: .unsigned(8)]), .flags),
        (card([0: .unsigned(UInt64.max)]), .flags),
        (card([13: .array([])]), .custom),
    ]
    for (map, key) in shapes {
        #expect(throws: CardError.notCanonical(key)) { try Card(cbor: map) }
    }
}

/// The mechanism the invariant protects: `signingBytes` is built by re-encoding,
/// so if a decode-and-re-encode moves a byte, a signature made over the card as
/// it was sent no longer matches the card as it was read.
@Test func signingBytesSurviveADecodeAndReEncode() throws {
    let id = CBOR.bytes(personaID)
    for extra in [[UInt64: CBOR](), [21: .unsigned(0)], [18: .unsigned(0)], [0: .unsigned(8), 5: .text("nnix.com")]] {
        var map: [CBOR: CBOR] = [.unsigned(16): id, .unsigned(17): .unsigned(2438),
                                 .unsigned(14): .bytes([UInt8](repeating: 2, count: 32))]
        for (key, value) in extra { map[.unsigned(key)] = value }
        let original = CBOR.map(map)
        let card = try Card(cbor: original)
        // No signature to strip, so signing bytes are the whole map as sent.
        #expect(card.signingBytes == original.encoded, "signing bytes moved for \(extra.keys.sorted())")
        let again = try Card(cbor: CBOR.decode(card.cbor.encoded))
        #expect(again.signingBytes == card.signingBytes, "signing bytes are not stable")
    }
}
