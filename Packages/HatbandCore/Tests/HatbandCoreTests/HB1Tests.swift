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
