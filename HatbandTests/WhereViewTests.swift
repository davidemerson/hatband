import Foundation
import HatbandCore
import Testing
@testable import Hatband

/// The Where tab's timeline by place, and what VoiceOver hears for the map.
struct WhereViewTests {
    private let when = Date(timeIntervalSince1970: 1_800_000_000)

    private func person(_ id: UInt8, _ name: String, _ meetings: [(TimeInterval, String, Fix?)]) -> Person {
        var card = Card(personaID: [id, 2, 2, 2, 2, 2, 2, 2], issuedDay: 2438)
        card.name = name
        let encounters = meetings.map {
            Encounter(id: UUID(), date: when.addingTimeInterval($0.0), fix: $0.2, label: $0.1, note: "")
        }
        return Person(personaID: card.personaID, cardBytes: card.cbor.encoded, card: card, publicKey: nil,
                      keyFingerprint: nil, trust: .inPerson, source: .scan, tags: [], note: "", gpgKey: nil,
                      createdAt: when, updatedAt: when, encounters: encounters)
    }

    private let dublin = Fix(latitude: 53.3498, longitude: -6.2603, accuracy: 1000)
    private let lisbon = Fix(latitude: 38.7223, longitude: -9.1393, accuracy: 1000)

    /// Places come newest first, matched without case or accents and titled
    /// as most recently typed; unnamed meetings last.
    @Test func placesNewestFirstUnnamedLast() {
        let people = [
            person(1, "Bloom", [(0, "Davy Byrne's", dublin), (300, "Web Summit", lisbon)]),
            person(2, "Molly", [(200, "davy byrne's", dublin), (100, "", nil)]),
            person(3, "Stephen", [(400, "WEB SUMMIT", lisbon)]),
        ]
        let groups = WhereView.places(of: WhereView.stops(in: people))
        #expect(groups.map(\.label) == ["WEB SUMMIT", "davy byrne's", nil])
        #expect(groups[0].stops.map { $0.person.card.name } == ["Stephen", "Bloom"])
        #expect(groups[1].stops.map { $0.person.card.name } == ["Molly", "Bloom"])
        #expect(groups.last?.label == nil)
        #expect(groups.last?.stops.map { $0.person.card.name } == ["Molly"])
        #expect(Set(groups.map(\.id)).count == groups.count)
    }

    @Test func placesOfNothingIsNothing() {
        #expect(WhereView.places(of: []).isEmpty)
    }

    /// Meetings with a location, and the distinct rounded places among them.
    @Test func mapSummaryCountsMeetingsAndPlaces() {
        let people = [
            person(1, "Bloom", [(0, "", dublin), (100, "", lisbon), (200, "", nil)]),
            person(2, "Molly", [(300, "", dublin)]),
        ]
        #expect(WhereView.mapSummary(WhereView.stops(in: people)) == "Map: 3 meetings in 2 places")
        let one = [person(3, "Stephen", [(0, "", dublin)])]
        #expect(WhereView.mapSummary(WhereView.stops(in: one)) == "Map: 1 meeting in 1 place")
    }
}
