import Testing
@testable import HatbandCore

/// vCard 2.1, 3.0 and 4.0 and MECARD QR payloads, as other apps write them,
/// into `ForeignContact`. Hostile payloads are bounded and refused by name.

private func parse(_ text: String) throws -> ForeignContact {
    try ForeignContact.parse(text)
}

@Test func readsAVCardThreeFromAnotherApp() throws {
    let text = """
    BEGIN:VCARD\r
    VERSION:3.0\r
    N:Bloom;Leopold;Paula;Mr.;\r
    FN:Leopold Bloom\r
    ORG:Freeman's Journal;Advertising\r
    TITLE:Canvasser\\, advertisements\r
    TEL;TYPE=CELL,VOICE:+353 87 123 4567\r
    TEL;TYPE=WORK:+353 1 800 0000\r
    EMAIL;TYPE=INTERNET,PREF:henry.flower@example.ie\r
    item1.URL:https://example.org/~bloom\r
    item1.X-ABLabel:Home\r
    NOTE:Met at Davy Byrne's\\nGorgonzola\\; burgundy\r
    PHOTO;ENCODING=b;TYPE=JPEG:/9j/4AAQ\r
    END:VCARD\r
    """
    let contact = try parse(text)
    #expect(contact.name == "Leopold Bloom")
    #expect(contact.organization == "Freeman's Journal")
    #expect(contact.title == "Canvasser, advertisements")
    #expect(contact.phones == ["+353 87 123 4567", "+353 1 800 0000"])
    #expect(contact.emails == ["henry.flower@example.ie"])
    #expect(contact.urls == ["https://example.org/~bloom"])
    #expect(contact.note == "Met at Davy Byrne's\nGorgonzola; burgundy")
}

@Test func readsWhatHatbandItselfWrites() throws {
    var vcard = VCard(formattedName: "Molly Bloom")
    vcard.organization = "Gaiety Theatre"
    vcard.title = "Soprano"
    vcard.pronouns = "she/her"
    vcard.phone = "+353871234567"
    vcard.email = "molly@example.ie"
    vcard.links = [VCard.Link(label: "Website", url: "https://example.ie")]
    vcard.note = "Pronouns: she/her"
    let contact = try parse(vcard.text)
    #expect(contact.name == "Molly Bloom")
    #expect(contact.organization == "Gaiety Theatre")
    #expect(contact.title == "Soprano")
    #expect(contact.pronouns == "she/her")
    #expect(contact.phones == ["+353871234567"])
    #expect(contact.urls == ["https://example.ie"])
}

@Test func readsAVCardTwoOneWithQuotedPrintableAndCharsets() throws {
    // Soft line breaks, bare parameters, and three character sets.
    let text = [
        "BEGIN:VCARD",
        "VERSION:2.1",
        "N;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:M=C3=BCller;J=C3=BCrgen",
        "FN;CHARSET=ISO-8859-1;ENCODING=QUOTED-PRINTABLE:J=FCrgen M=FCller",
        "ORG;CHARSET=WINDOWS-1252;QUOTED-PRINTABLE:Caf=E9 =93Bloom=94",
        "TEL;CELL;VOICE:+49 151 2345678",
        "TEL;WORK;FAX:+49 30 1234567",
        "EMAIL;INTERNET:juergen@example.de",
        "NOTE;ENCODING=QUOTED-PRINTABLE:First line=0D=0Asecond l=",
        "ine, and =3D sign",
        "END:VCARD",
    ].joined(separator: "\r\n")
    let contact = try parse(text)
    #expect(contact.name == "Jürgen Müller")
    #expect(contact.organization == "Café \u{201C}Bloom\u{201D}")
    #expect(contact.phones == ["+49 151 2345678", "+49 30 1234567"])
    #expect(contact.emails == ["juergen@example.de"])
    #expect(contact.note == "First line\r\nsecond line, and = sign")
}

@Test func theStructuredNameStandsInForAMissingFN() throws {
    let text = "BEGIN:VCARD\nVERSION:4.0\nN:Bloom;Leopold;Paula;Mr.;Esq.\nTEL;VALUE=uri;TYPE=cell:tel:+353-87-123-4567\nEND:VCARD\n"
    let contact = try parse(text)
    #expect(contact.name == "Mr. Leopold Paula Bloom Esq.")
    #expect(contact.phones == ["tel:+353-87-123-4567"])
    let sparse = try parse("BEGIN:VCARD\nVERSION:3.0\nN:Bloom;;;;\nEND:VCARD")
    #expect(sparse.name == "Bloom")
}

@Test func roleAndPronounsAreRead() throws {
    let contact = try parse("BEGIN:VCARD\nVERSION:4.0\nFN:Molly\nROLE:Lead\nPRONOUNS:she/her\nEND:VCARD")
    #expect(contact.title == "Lead")
    #expect(contact.pronouns == "she/her")
    let both = try parse("BEGIN:VCARD\nVERSION:3.0\nFN:Molly\nROLE:Lead\nTITLE:Soprano\nEND:VCARD")
    #expect(both.title == "Soprano", "TITLE wins over ROLE wherever it appears")
}

@Test func foldedLinesAndLooseEndingsAreRead() throws {
    let text = "\u{FEFF}  begin:vcard\nversion:3.0\nfn:Leopold\n  Bloom\nemail:a@\n\tb.ie\nNOTE:x\n"
    let contact = try parse(text)
    #expect(contact.name == "Leopold Bloom", "the fold drops one space, not two")
    #expect(contact.emails == ["a@b.ie"])
    #expect(contact.note == "x")
    let afterEnd = try parse("BEGIN:VCARD\nFN:A\nEND:VCARD\nFN:B\nEMAIL:evil@x.ie\n")
    #expect(afterEnd.name == "A")
    #expect(afterEnd.emails.isEmpty)
}

@Test func readsMECARD() throws {
    let contact = try parse("MECARD:N:Bloom,Leopold;ORG:Freeman's Journal;TEL:+353871234567;TEL:+35318000000;EMAIL:henry.flower@example.ie;URL:https\\://example.org/~bloom;NOTE:Davy Byrne's\\; 1pm;;")
    #expect(contact.name == "Leopold Bloom")
    #expect(contact.organization == "Freeman's Journal")
    #expect(contact.phones == ["+353871234567", "+35318000000"])
    #expect(contact.emails == ["henry.flower@example.ie"])
    #expect(contact.urls == ["https://example.org/~bloom"])
    #expect(contact.note == "Davy Byrne's; 1pm")
    let unescapedColon = try parse("mecard:N:Bloom;URL:https://example.org;;")
    #expect(unescapedColon.urls == ["https://example.org"], "only the first colon ends the key")
    #expect(unescapedColon.name == "Bloom")
    let escapedComma = try parse("MECARD:N:Bloom\\, Jr.,Leopold;;")
    #expect(escapedComma.name == "Leopold Bloom, Jr.")
}

@Test func refusesWhatIsNotAContact() {
    for text in ["", "   ", "https://hatband.link/#1AAAA", "BEGIN:VCALENDAR\nEND:VCALENDAR", "WIFI:S:x;;", "MECARD", "xBEGIN:VCARD"] {
        #expect(throws: ForeignContact.Error.notAContact, "\(text)") { try parse(text) }
    }
    #expect(throws: ForeignContact.Error.empty) { try parse("BEGIN:VCARD\nVERSION:3.0\nEND:VCARD") }
    #expect(throws: ForeignContact.Error.empty) { try parse("BEGIN:VCARD\nFN:   \nTEL:\nEND:VCARD") }
    #expect(throws: ForeignContact.Error.empty) { try parse("MECARD:;;") }
    #expect(throws: ForeignContact.Error.unsupportedVersion("5.0")) { try parse("BEGIN:VCARD\nVERSION:5.0\nFN:x\nEND:VCARD") }
}

@Test func hostilePayloadsAreBoundedOrRefused() {
    let huge = "BEGIN:VCARD\nFN:" + String(repeating: "a", count: ForeignContact.maxBytes) + "\nEND:VCARD"
    #expect(throws: ForeignContact.Error.tooLarge(huge.utf8.count)) { try parse(huge) }
    let tenMB = String(repeating: "x", count: 10 << 20)
    #expect(throws: ForeignContact.Error.tooLarge(10 << 20)) { try parse(tenMB) }
    for control in ["\u{0}", "\u{7}", "\u{1B}", "\u{7F}", "\u{0B}"] {
        #expect(throws: ForeignContact.Error.controlCharacter) { try parse("BEGIN:VCARD\nFN:a\(control)b\nEND:VCARD") }
        #expect(throws: ForeignContact.Error.controlCharacter) { try parse("MECARD:N:a\(control)b;;") }
    }
}

@Test func listsStopAtTheEntryCap() throws {
    let lines = (0..<50).map { "TEL:+3538700\(1000 + $0)\nEMAIL:a\($0)@b.ie\nURL:https://x\($0).ie" }
    let contact = try parse("BEGIN:VCARD\n" + lines.joined(separator: "\n") + "\nEND:VCARD")
    #expect(contact.phones.count == ForeignContact.maxEntries)
    #expect(contact.emails.count == ForeignContact.maxEntries)
    #expect(contact.urls.first == "https://x0.ie")
    #expect(contact.urls.count == ForeignContact.maxEntries)
}

/// Encoded controls, line breaks and overrides come through as what they
/// spell: nothing is repaired here, and `FieldValidator` names each one.
@Test func encodedHazardsArriveDecodedForTheValidator() throws {
    let text = "BEGIN:VCARD\nVERSION:2.1\nFN;ENCODING=QUOTED-PRINTABLE:Bl=00oom=E2=80=AE\nTEL:+1\\n555\nEMAIL:a@b.ie\\nBCC:c@d.ie\nEND:VCARD"
    let contact = try parse(text)
    #expect(contact.name == "Bl\u{0}oom\u{202E}")
    #expect(FieldValidator.name(contact.name ?? "", limits: .qr).isAccepted == false)
    #expect(contact.phones == ["+1\n555"])
    #expect(FieldValidator.phone(contact.phones[0], limits: .qr).isAccepted == false)
    #expect(contact.emails == ["a@b.ie\nBCC:c@d.ie"])
    #expect(FieldValidator.email(contact.emails[0], limits: .qr).isAccepted == false)
}

@Test func malformedQuotedPrintableIsKeptAsWritten() throws {
    let contact = try parse("BEGIN:VCARD\nFN;ENCODING=QUOTED-PRINTABLE:a=ZZb=4\nEND:VCARD")
    #expect(contact.name == "a=ZZb=4")
    let soft = try parse("BEGIN:VCARD\nFN;ENCODING=QUOTED-PRINTABLE:trailing=\n")
    #expect(soft.name == "trailing")
    let bad = try parse("BEGIN:VCARD\nFN;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:a=FFb\nEND:VCARD")
    #expect(bad.name == "a\u{FFFD}b")
    let unknown = try parse("BEGIN:VCARD\nFN;CHARSET=KOI8-R;ENCODING=QUOTED-PRINTABLE:=C3=A9\nEND:VCARD")
    #expect(unknown.name == "é", "an unknown charset is read as UTF-8")
}

/// Deterministic fuzz: random fragments of vCard and MECARD syntax never
/// crash the parser, and anything it returns respects its own bounds.
@Test func fuzzedPayloadsNeverEscapeTheBounds() {
    let fragments = ["BEGIN:VCARD", "END:VCARD", "MECARD:", "\n", "\r\n", " ", "\t", ":", ";", ",", "\\", "=", "=0D", "=C3",
                     "FN", "N", "TEL", "EMAIL", "URL", "NOTE", "ORG", "TITLE", "ENCODING=QUOTED-PRINTABLE", "CHARSET=",
                     "VERSION:2.1", "VERSION:4.0", "\"", "item1.", "a", "é", "水", "🎩", "\u{202E}", "+353", "@", ".ie"]
    var state: UInt64 = 0x9E37_79B9_7F4A_7C15
    func next(_ n: Int) -> Int {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Int(state % UInt64(n))
    }
    for round in 0..<2000 {
        var text = round.isMultiple(of: 2) ? "BEGIN:VCARD\n" : "MECARD:"
        for _ in 0..<next(80) { text += fragments[next(fragments.count)] }
        guard let contact = try? ForeignContact.parse(text) else { continue }
        #expect(!contact.isEmpty)
        #expect(contact.phones.count <= ForeignContact.maxEntries)
        #expect(contact.emails.count <= ForeignContact.maxEntries)
        #expect(contact.urls.count <= ForeignContact.maxEntries)
        for value in [contact.name, contact.organization, contact.title, contact.note].compactMap({ $0 }) + contact.phones {
            #expect(!value.isEmpty)
            #expect(value.utf8.count <= ForeignContact.maxBytes * 2)
        }
    }
}
