import Testing
@testable import HatbandCore

private let personaID: [UInt8] = [8, 7, 6, 5, 4, 3, 2, 1]

private func card() -> Card {
    var c = Card(personaID: personaID, issuedDay: 2438)
    c.name = "Henry Flower"
    c.email = "henry@flower.ie"
    c.color = 1
    return c
}

@Test func urlFormIsPrefixedTaggedBase32() throws {
    let url = HB1.url(for: card())
    #expect(url.hasPrefix("https://hatband.link/#1"))
    let fragment = url.dropFirst("https://hatband.link/#1".count)
    #expect(fragment.allSatisfy { "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567".contains($0) })
    #expect(try HB1.decode(url: url) == card())
}

@Test(arguments: [
    "HTTPS://HATBAND.LINK/#",
    "https://Hatband.Link/#",
    "  https://hatband.link/#",
    "#",
    "",
])
func decodesUrlVariants(prefix: String) throws {
    let body = String(HB1.url(for: card()).dropFirst(HB1.urlPrefix.count))
    #expect(try HB1.decode(url: prefix + body + (prefix.hasPrefix(" ") ? " " : "")) == card())
    #expect(try HB1.decode(url: prefix + body.lowercased()) == card())
}

@Test func rejectsForeignAndFutureForms() {
    let body = String(HB1.url(for: card()).dropFirst(HB1.urlPrefix.count))
    #expect(throws: HB1.Error.notHatband) { try HB1.decode(url: "https://example.com/#" + body) }
    #expect(throws: HB1.Error.notHatband) { try HB1.decode(url: "https://hatband.link/card#" + body) }
    #expect(throws: HB1.Error.notHatband) { try HB1.decode(url: "http://hatband.link/#" + body) }
    #expect(throws: HB1.Error.unsupportedFormat("9")) { try HB1.decode(url: "https://hatband.link/#9" + body.dropFirst()) }
    #expect(throws: HB1.Error.notHatband) { try HB1.decode(url: "https://hatband.link/#") }
    #expect(throws: HB1.Error.notHatband) { try HB1.decode(url: "https://hatband.link/#1!!" ) }
    #expect(throws: HB1.Error.notHatband) { try HB1.decode(url: "BEGIN:VCARD") }
}

@Test func fileFormHasMagic() throws {
    let bytes = HB1.fileBytes(for: card())
    #expect(Array(bytes.prefix(4)) == [0x48, 0x42, 0x31, 0x00])
    #expect(try HB1.decode(file: bytes) == card())
    #expect(throws: HB1.Error.badMagic) { try HB1.decode(file: Array(bytes.dropFirst())) }
    #expect(throws: HB1.Error.badMagic) { try HB1.decode(file: []) }
}

@Test func enforcesSizeCeiling() {
    var big = card()
    big.photo = [UInt8](repeating: 0, count: HB1.maxBytes)
    let bytes = big.cbor.encoded
    #expect(throws: HB1.Error.tooLarge(bytes.count)) { try HB1.decode(cbor: bytes) }
    #expect(throws: HB1.Error.tooLarge(bytes.count)) { try HB1.decode(file: HB1.fileMagic + bytes) }
}

@Test func cborErrorsSurface() {
    #expect(throws: CBORError.self) { try HB1.decode(cbor: [0xff]) }
    #expect(throws: CardError.notAMap) { try HB1.decode(cbor: [0x00]) }
}

@Test func encodedSizeMatchesCBOR() {
    #expect(HB1.encodedSize(of: card()) == card().cbor.encoded.count)
    // Typical unsigned name+email card stays well inside the compact budget.
    #expect(HB1.encodedSize(of: card()) < 60)
}

/// The fragment's length is judged before it is decoded, as `site/src/hb1.js`
/// has always done. Decoding first meant a 10 MB universal link allocated about
/// 6 MB of Base32 output before `maxBytes` could refuse it, and nothing tested
/// the boundary on this side at all.
@Test func anOversizeFragmentIsRefusedBeforeDecoding() {
    #expect(HB1.maxFragmentCharacters == 52_429, "the site pins the same number")

    let atLimit = HB1.urlPrefix + "1" + String(repeating: "A", count: HB1.maxFragmentCharacters)
    // Valid length, meaningless content: it gets past the ceiling and fails later.
    #expect(throws: (any Error).self) { try HB1.decode(url: atLimit) }

    let over = HB1.urlPrefix + "1" + String(repeating: "A", count: HB1.maxFragmentCharacters + 1)
    #expect(throws: HB1.Error.self) { try HB1.decode(url: over) }
    do {
        _ = try HB1.decode(url: over)
        Issue.record("an oversize fragment was accepted")
    } catch let error as HB1.Error {
        guard case .tooLarge = error else {
            Issue.record("expected .tooLarge, got \(error)")
            return
        }
    } catch {
        Issue.record("expected HB1.Error, got \(error)")
    }

    // Ten megabytes: the case that used to allocate six before refusing.
    let huge = HB1.urlPrefix + "1" + String(repeating: "A", count: 10 << 20)
    #expect(throws: HB1.Error.self) { try HB1.decode(url: huge) }
}

/// The ceiling counts what the site counts: Unicode scalars, trailing `=`
/// excluded. A 32 KB card's fragment sits exactly on it, and padding the page
/// strips used to push the same card over here; a combining mark, one
/// `Character` with the letter before it, used to slip a scalar past it.
@Test func theFragmentCeilingCountsScalarsWithoutPadding() throws {
    var card = Card(personaID: [UInt8](repeating: 1, count: 8), issuedDay: 2438)
    card.photo = []
    card.photo = [UInt8](repeating: 0x11, count: HB1.maxBytes - card.cbor.encoded.count - 2)
    #expect(card.cbor.encoded.count == HB1.maxBytes)
    let url = HB1.url(for: card)
    #expect(url.utf8.count - HB1.urlPrefix.utf8.count - 1 == HB1.maxFragmentCharacters)
    #expect(try HB1.decode(url: url) == card)
    #expect(try HB1.decode(url: url + "======") == card, "padding is not part of the count")

    let marked = "#1" + String(repeating: "A\u{301}", count: HB1.maxFragmentCharacters / 2 + 1)
    #expect(marked.dropFirst(2).count <= HB1.maxFragmentCharacters, "fewer Characters than the ceiling")
    do {
        _ = try HB1.decode(url: marked)
        Issue.record("a fragment over the ceiling in scalars was decoded")
    } catch let error as HB1.Error {
        guard case .tooLarge = error else {
            Issue.record("expected .tooLarge, got \(error)")
            return
        }
    }
}

/// Key 22 is a floor on the reader. A card that names one above
/// `readerVersion` still decodes, so the scanner knows it found a Hatband
/// card; it is `needsNewerReader`, which the review refuses. The site holds
/// the same number (`HB1_READER_VERSION`).
@Test func aCardForANewerReaderDecodesAndSaysSo() throws {
    #expect(HB1.readerVersion == 1)
    var card = Card(personaID: [UInt8](repeating: 1, count: 8), issuedDay: 2438)
    card.name = "Leopold Bloom"
    #expect(!card.needsNewerReader, "no key 22 is any reader")
    for (floor, newer) in [(UInt8(0), false), (1, false), (2, true), (255, true)] {
        card.minReader = floor
        let read = try HB1.decode(url: HB1.url(for: card))
        #expect(read.minReader == floor)
        #expect(read.needsNewerReader == newer, "minReader \(floor)")
    }
}
