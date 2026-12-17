import Testing
@testable import HatbandCore

/// Keys 24 (pronouns) and 25 (title or role): text, on the full and file forms
/// only, two CBOR bytes a key, and no `minReader`, because a 1.0 reader carries
/// unknown keys through and its signature still verifies.

private let id: [UInt8] = [2, 4, 6, 8, 10, 12, 14, 16]

@Test func theKeysAreTwentyFourAndTwentyFive() {
    #expect(FieldKey.pronouns.rawValue == 24)
    #expect(FieldKey.title.rawValue == 25)
    #expect(!FieldKey.channels.contains(.pronouns) && !FieldKey.channels.contains(.title))
    #expect(!FieldKey.heavy.contains(.pronouns) && !FieldKey.heavy.contains(.title))
}

@Test func pronounsAndTitleRoundTripAsText() throws {
    var card = Card(personaID: id, issuedDay: 2438)
    card.name = "Molly Bloom"
    card.pronouns = "she/her"
    card.title = "Soprano"
    let map = try #require(card.cbor.mapValue)
    #expect(map[.unsigned(24)] == .text("she/her"))
    #expect(map[.unsigned(25)] == .text("Soprano"))
    // Keys 0x18 0x18 and 0x18 0x19: one byte more each than key 1 costs.
    #expect(card.cbor.encoded.count == Card(personaID: id, issuedDay: 2438).cbor.encoded.count
        + (1 + 1 + 11) + (2 + 1 + 7) + (2 + 1 + 7))
    let read = try HB1.decode(url: HB1.url(for: card))
    #expect(read == card)
    #expect(read.unknown.isEmpty, "known keys now, not carried as unknown")
    #expect(read.minReader == nil)
}

@Test func theWrongTypeIsRefused() {
    for key in [FieldKey.pronouns, .title] {
        let map: CBOR = .map([.unsigned(16): .bytes(id), .unsigned(17): .unsigned(1), .unsigned(key.rawValue): .unsigned(1)])
        #expect(throws: CardError.wrongType(key)) { try Card(cbor: map) }
    }
}

/// What a 1.0 reader did with them, re-run by hand: unknown keys, kept
/// verbatim, so the signature over a 1.1 card verifies on a 1.0 phone.
@Test func anOlderReaderCarriesThemThrough() throws {
    var card = Card(personaID: id, issuedDay: 2438)
    card.pronouns = "they/them"
    card.title = "Canvasser"
    let bytes = card.cbor.encoded
    var map = try #require(CBOR.decode(bytes).mapValue)
    let carried = map.filter { $0.key == .unsigned(24) || $0.key == .unsigned(25) }
    map[.unsigned(24)] = nil
    map[.unsigned(25)] = nil
    var older = try Card(cbor: .map(map))
    older.unknown = carried
    #expect(older.cbor.encoded == bytes)
}

@Test func theValidatorChecksThemAsText() {
    #expect(FieldValidator.pronouns("she/her", limits: .qr) == .ok)
    #expect(FieldValidator.pronouns("ze/hir/hirs", limits: .qr) == .ok)
    #expect(FieldValidator.pronouns(String(repeating: "a", count: 33), limits: .qr) == .reject("over 32 bytes"))
    #expect(FieldValidator.pronouns("she\u{202E}her", limits: .qr) == .reject("bidirectional control character"))
    #expect(FieldValidator.pronouns("she\nher", limits: .qr).isAccepted == false)
    #expect(FieldValidator.pronouns(" ", limits: .qr) == .reject("empty"))
    #expect(FieldValidator.title("Advertisement canvasser", limits: .qr) == .ok)
    #expect(FieldValidator.title(String(repeating: "a", count: 64), limits: .qr) == .ok)
    #expect(FieldValidator.title(String(repeating: "a", count: 65), limits: .qr) == .reject("over 64 bytes"))
    #expect(FieldValidator.title("CEO\u{200B}", limits: .file) == .reject("invisible character"))
}

private func profile() -> Profile {
    var p = Profile()
    p.name = "Leopold Bloom"
    p.company = "Freeman's Journal"
    p.pronouns = "he/him"
    p.title = "Advertisement canvasser"
    p.email = "bloom@example.ie"
    return p
}

@Test func theLockScreenTierNeverCarriesThem() {
    let persona = Persona(id: id, label: "Work", keyIndex: 0, channels: [.email], lockScreenChannels: [.email])
    let compact = CardBuilder.card(profile: profile(), persona: persona, form: .lockScreen, issuedDay: 1)
    #expect(compact.pronouns == nil && compact.title == nil)
    for form in [CardForm.fullQR, .file] {
        let card = CardBuilder.card(profile: profile(), persona: persona, form: form, issuedDay: 1)
        #expect(card.pronouns == "he/him")
        #expect(card.title == "Advertisement canvasser")
    }
}

@Test func aTitleGoesWhereTheCompanyGoes() {
    let persona = Persona(id: id, label: "Personal", keyIndex: 0, includeCompany: false)
    let card = CardBuilder.card(profile: profile(), persona: persona, form: .fullQR, issuedDay: 1)
    #expect(card.company == nil && card.title == nil)
    #expect(card.pronouns == "he/him", "pronouns travel with the name")
    var alias = profile()
    alias.pronouns = nil
    alias.title = "Correspondent"
    let henry = Persona(id: id, label: "Henry", keyIndex: 1, aliasProfile: alias)
    let aliasCard = CardBuilder.card(profile: profile(), persona: henry, form: .file, issuedDay: 1)
    #expect(aliasCard.pronouns == nil, "an alias says only what its own profile says")
    #expect(aliasCard.title == "Correspondent")
}

@Test func theVCardWritesTitleAndPronouns() throws {
    var vcard = VCard(formattedName: "Molly Bloom")
    vcard.organization = "Gaiety Theatre"
    vcard.title = "Soprano; lead"
    vcard.pronouns = "she/her"
    let text = vcard.text
    #expect(text.contains("\r\nORG:Gaiety Theatre\r\nTITLE:Soprano\\; lead\r\n"))
    #expect(text.contains("\r\nX-PRONOUNS:she/her\r\n"))
    let read = try VCard.parseBasic(text)
    #expect(read.title == "Soprano; lead")
    #expect(read.pronouns == "she/her")
    #expect(read == vcard)
    #expect(!VCard(formattedName: "x").text.contains("TITLE"))
    #expect(!VCard(formattedName: "x").text.contains("PRONOUNS"))
}
