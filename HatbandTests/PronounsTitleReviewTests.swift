import Foundation
import HatbandCore
import Testing
@testable import Hatband

/// Keys 24 and 25 through the review and the vCard. A review that did not list
/// them would have dropped them from every accepted card without a word.
struct PronounsTitleReviewTests {
    private func card() -> Card {
        var card = Card(personaID: [UInt8](repeating: 5, count: 8), issuedDay: 2438)
        card.name = "Molly Bloom"
        card.company = "Gaiety Theatre"
        card.email = "molly@example.ie"
        card.pronouns = "she/her"
        card.title = "Soprano"
        return card
    }

    @Test func theReviewListsAndKeepsThem() {
        let review = Review.make(card: card(), source: .scan, people: [])
        #expect(review.items.map(\.id) == ["name", "pronouns", "title", "company", "email"])
        #expect(review.items.allSatisfy { $0.verdict == .ok })
        #expect(review.acceptedCard.pronouns == "she/her")
        #expect(review.acceptedCard.title == "Soprano")
        var without = review
        for index in without.items.indices where without.items[index].id == CardFields.pronouns {
            without.items[index].included = false
        }
        #expect(without.acceptedCard.pronouns == nil)
        #expect(without.acceptedCard.title == "Soprano")
    }

    @Test func aHostileValueIsDroppedWithItsReason() {
        var hostile = card()
        hostile.pronouns = "she\u{202E}her"
        hostile.title = String(repeating: "a", count: 65)
        let review = Review.make(card: hostile, source: .scan, people: [])
        #expect(!review.items.contains { $0.id == CardFields.pronouns || $0.id == CardFields.title })
        #expect(review.dropped.contains("Pronouns: bidirectional control character"))
        #expect(review.dropped.contains("Title: over 64 bytes"))
    }

    /// The same bytes `cardVCard` in `site/src/hb1.js` writes for this card.
    @Test func theVCardMatchesTheSite() throws {
        let card = card()
        let person = Person(personaID: card.personaID, cardBytes: card.cbor.encoded, card: card, publicKey: nil,
                            keyFingerprint: nil, trust: .inPerson, source: .scan, tags: [], note: "", gpgKey: nil,
                            createdAt: Date(), updatedAt: Date(), encounters: [])
        let site = "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Bloom;Molly;;;\r\nFN:Molly Bloom\r\nORG:Gaiety Theatre\r\nTITLE:Soprano\r\n"
            + "EMAIL;TYPE=INTERNET:molly@example.ie\r\nNOTE:Pronouns: she/her\r\nX-PRONOUNS:she/her\r\n"
            + "X-HATBAND-PERSONA:0505050505050505\r\nX-HATBAND-ISSUED-DAY:2438\r\nEND:VCARD\r\n"
        #expect(Links.vcard(for: person, met: nil).text == site)
        let met = try VCard.parseBasic(Links.vcard(for: person, met: "Met 16 Jun 2026").text)
        #expect(met.note == "Met 16 Jun 2026\nPronouns: she/her")
        #expect(met.title == "Soprano")
        #expect(met.pronouns == "she/her")
    }
}
