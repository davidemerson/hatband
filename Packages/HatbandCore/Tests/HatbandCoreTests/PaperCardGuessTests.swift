import Testing
@testable import HatbandCore

/// `PaperCardGuess` over lines as Vision returns them, top to bottom, with
/// heights where a recognizer gives them. The first candidate of each kind is
/// the guess; the rest are what the review offers when it is wrong.

private func guess(_ lines: [(String, Double?)]) -> PaperCardGuess {
    PaperCardGuess(lines: lines.map { PaperCardGuess.Line($0.0, height: $0.1) })
}

private func guess(_ lines: [String]) -> PaperCardGuess {
    PaperCardGuess(lines: lines.map { PaperCardGuess.Line($0) })
}

@Test func aConventionalCard() {
    let card = guess([
        ("Freeman's Journal", 18),
        ("Leopold Bloom", 30),
        ("Advertisement Canvasser", 14),
        ("T: +353 87 123 4567", 11),
        ("F: +353 1 800 0000", 11),
        ("henry.flower@freemansjournal.ie", 11),
        ("www.freemansjournal.ie", 11),
        ("7 Eccles Street, Dublin 7", 11),
    ])
    #expect(card.names.first?.value == "Leopold Bloom")
    #expect(card.titles.first?.value == "Advertisement Canvasser")
    #expect(card.companies.first?.value == "Freeman's Journal")
    #expect(card.phones.map(\.value) == ["+353 87 123 4567", "+353 1 800 0000"], "the fax ranks below the phone")
    #expect(card.phones[1].confidence < card.phones[0].confidence)
    #expect(card.emails.map(\.value) == ["henry.flower@freemansjournal.ie"])
    #expect(card.urls.map(\.value) == ["www.freemansjournal.ie"])
    let contact = card.contact
    #expect(contact.name == "Leopold Bloom")
    #expect(contact.organization == "Freeman's Journal")
    #expect(contact.title == "Advertisement Canvasser")
    #expect(contact.phones.count == 2)
}

@Test func withoutHeightsTheEmailPicksTheName() {
    let card = guess([
        "Acme Widgets Ltd",
        "Jane Doe",
        "Chief Technology Officer",
        "jane.doe@acme.example.com",
        "Mobile 07700 900123",
        "https://acme.example.com/team",
    ])
    #expect(card.names.first?.value == "Jane Doe")
    #expect(card.names.first.map { $0.confidence > 0.5 } == true)
    #expect(card.companies.first?.value == "Acme Widgets Ltd")
    #expect(card.titles.first?.value == "Chief Technology Officer")
    #expect(card.phones.first?.value == "07700 900123")
    #expect(card.phones.first.map { $0.confidence >= 0.85 } == true, "a Mobile label")
    #expect(card.urls.first?.value == "https://acme.example.com/team")
}

@Test func severalTokensOnOneLine() {
    let card = guess(["e: molly@gaiety.ie | w: gaiety.ie | +353 1 677 1717"])
    #expect(card.emails.map(\.value) == ["molly@gaiety.ie"])
    #expect(card.urls.map(\.value) == ["gaiety.ie"])
    #expect(card.phones.map(\.value) == ["+353 1 677 1717"])
    #expect(card.names.isEmpty && card.companies.isEmpty && card.titles.isEmpty)
}

@Test func theCompanyCanComeFromTheEmailDomain() {
    let card = guess(["Molly Bloom", "Gaiety", "Soprano", "molly@gaiety.ie"])
    #expect(card.companies.first?.value == "Gaiety")
    #expect(card.names.first?.value == "Molly Bloom")
    #expect(card.titles.first?.value == "Soprano" || card.titles.isEmpty)
    let personal = guess(["Molly Bloom", "molly.bloom@gmail.com"])
    #expect(personal.companies.allSatisfy { $0.confidence < 0.5 }, "a mail provider names no company")
}

@Test func namesInOtherScriptsAndWithParticles() {
    #expect(guess(["Ludwig van Beethoven"]).names.first?.value == "Ludwig van Beethoven")
    #expect(guess(["山田 太郎"]).names.first?.value == "山田 太郎", "a script without case")
    #expect(guess(["Zoë Blöm"]).names.first?.value == "Zoë Blöm")
    #expect(guess(["leopold bloom"]).names.isEmpty, "lowercase words are not a name")
    #expect(guess(["Bloom"]).names.isEmpty, "one word is not enough")
    #expect(guess(["Suite 200 Main Street"]).names.isEmpty, "digits are an address")
}

@Test func numbersThatAreNotPhones() {
    let card = guess(["Dublin 7", "Est. 1904", "VAT IE1234567X", "D07 X2Y3", "2026-06-16", "ISBN 9780141182803 1"])
    #expect(card.phones.isEmpty, "\(card.phones.map(\.value))")
    let long = guess(["+1 234 567 890 123 456 789"])
    #expect(long.phones.isEmpty, "more digits than E.164 allows")
    let bracketed = guess(["Tel (01) 677 1717"])
    #expect(bracketed.phones.map(\.value) == ["(01) 677 1717"])
}

@Test func emailsAndURLsHaveTheirShape() {
    let card = guess(["Email: Henry.Flower@Example.IE.", "mailto:a@b.ie", "a@b", "@bloom", "x@y@z.ie", "not.an.email@", "lbloom.github.io"])
    #expect(card.emails.map(\.value) == ["Henry.Flower@Example.IE", "a@b.ie"])
    #expect(card.urls.map(\.value) == ["lbloom.github.io"])
    #expect(guess(["file.txt", "e.g.", "Ltd.", "v1.2"]).urls.isEmpty)
}

@Test func candidatesAreRankedAndDeduplicated() {
    let card = guess([("Leopold Bloom", 12), ("Henry Flower", 28), ("Leopold Bloom", 12), ("lbloom@example.ie", 10)])
    #expect(card.names.map(\.value) == ["Henry Flower", "Leopold Bloom"] || card.names.map(\.value) == ["Leopold Bloom", "Henry Flower"])
    #expect(Set(card.names.map(\.value)).count == card.names.count)
    for list in [card.names, card.titles, card.companies, card.phones, card.emails, card.urls] {
        #expect(zip(list, list.dropFirst()).allSatisfy { $0.confidence >= $1.confidence })
        #expect(list.allSatisfy { (0...1).contains($0.confidence) })
    }
}

@Test func emptyAndDegenerateInput() {
    let empty = guess([String]())
    #expect(empty.names.isEmpty && empty.phones.isEmpty && empty.contact.isEmpty)
    let blank = guess(["", "   ", "\t"])
    #expect(blank.contact.isEmpty)
    let heights = guess([("Leopold Bloom", .nan), ("Henry Flower", -3), ("Molly Bloom", .infinity)])
    #expect(heights.names.count == 3, "unusable heights are ignored, not trusted")
}

/// Hostile recognizer output: enormous lines, thousands of lines, controls
/// and overrides. The guess stays bounded and returns text as it was read,
/// for `FieldValidator` to refuse.
@Test func hostileInputIsBounded() {
    let huge = String(repeating: "A", count: 100_000) + " +353871234567"
    let card = guess([huge])
    #expect(card.phones.isEmpty, "cut at maxLineScalars before the number")
    let many = guess((0..<10_000).map { "Name Number\($0 % 10 == 0 ? "" : " X")" })
    #expect(many.names.allSatisfy { $0.line < PaperCardGuess.maxLines })
    let hidden = guess(["Leo\u{202E}pold Bloom", "a\u{0}b@example.ie", "+353\u{200B}87 123 4567"])
    for candidate in hidden.names {
        #expect(FieldValidator.name(candidate.value, limits: .qr).isAccepted == false)
    }
    #expect(hidden.emails.isEmpty, "a control is not atext")
    let digits = guess([String(repeating: "1 ", count: 5_000)])
    #expect(digits.phones.allSatisfy { $0.value.unicodeScalars.filter(\.isASCIIDigit).count <= 15 })
}

@Test func fuzzedLinesNeverEscapeTheBounds() {
    let words = ["Leopold", "Bloom", "Ltd", "CEO", "+353", "87", "123", "4567", "@", "a@b.ie", "www.x.ie", "https://", "Fax",
                 "T:", "|", "水", "\u{202E}", "(01)", "-", ".", "Director", "of", "van", "é", "🎩", "\u{301}"]
    var state: UInt64 = 0xD1B5_4A32_D192_ED03
    func next(_ n: Int) -> Int {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Int(state % UInt64(n))
    }
    for _ in 0..<500 {
        let lines = (0..<next(14)).map { _ in
            PaperCardGuess.Line((0..<next(8)).map { _ in words[next(words.count)] }.joined(separator: " "),
                                height: next(3) == 0 ? nil : Double(next(40)))
        }
        let card = PaperCardGuess(lines: lines)
        for list in [card.names, card.titles, card.companies, card.phones, card.emails, card.urls] {
            #expect(list.allSatisfy { !$0.value.isEmpty && (0...1).contains($0.confidence) && $0.line < lines.count })
        }
        #expect(card.contact.phones.count <= ForeignContact.maxEntries)
    }
}
