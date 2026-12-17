import Foundation
import HatbandCore
import Testing
@testable import Hatband

/// Key 22 above `HB1.readerVersion`: the card decodes, so the scanner stops on
/// it, and the review lists nothing and refuses to save it, saying why.
struct NewerCardReviewTests {
    private func card(minReader: UInt8?) -> Card {
        var card = Card(personaID: [UInt8](repeating: 9, count: 8), issuedDay: 2438)
        card.name = "Leopold Bloom"
        card.email = "henry.flower@example.ie"
        card.minReader = minReader
        return card
    }

    @Test func aNewerCardIsRefusedWithItsReason() throws {
        let newer = card(minReader: HB1.readerVersion + 1)
        #expect(ScanView.isCard(HB1.url(for: newer)), "still a Hatband card to the scanner")
        let review = Review.make(card: newer, source: .scan, people: [])
        #expect(review.items.isEmpty)
        #expect(review.dropped.isEmpty)
        #expect(review.outcome == .rejected(AppError.newerCard.message))
        #expect(review.acceptedCard.name == nil)
        #expect(AppError.newerCard.message == "This card was made by a newer Hatband. Update Hatband to read it.")
    }

    @Test func aCardThisReaderSatisfiesIsReviewed() {
        for floor in [nil, 0, HB1.readerVersion] as [UInt8?] {
            let review = Review.make(card: card(minReader: floor), source: .scan, people: [])
            #expect(review.outcome == .new, "minReader \(String(describing: floor))")
            #expect(review.items.map(\.id) == ["name", "email"])
        }
    }
}
