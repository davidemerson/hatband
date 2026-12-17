import Foundation
import HatbandCore
import Testing
@testable import Hatband

/// Many people as one `.vcf`: each card exactly as Share as vCard builds
/// it, one after another, and every value escaped.
struct BulkVCardTests {
    private let when = Date(timeIntervalSince1970: 1_800_000_000)

    private func person(_ id: UInt8, name: String, company: String? = nil, tags: [String] = [],
                        met: Bool = false) -> Person {
        var card = Card(personaID: [id, 1, 1, 1, 1, 1, 1, 1], issuedDay: 2438)
        card.name = name
        card.company = company
        let encounters = met ? [Encounter(id: UUID(), date: when, fix: Fix(latitude: 53.34, longitude: -6.26, accuracy: 900),
                                          label: "Davy Byrne's", note: "Gorgonzola")] : []
        return Person(personaID: card.personaID, cardBytes: card.cbor.encoded, card: card, publicKey: nil,
                      keyFingerprint: nil, trust: .inPerson, source: .scan, tags: tags, note: "private", gpgKey: nil,
                      createdAt: when, updatedAt: when, encounters: encounters)
    }

    private func cards(in text: String) -> [String] {
        text.components(separatedBy: "END:VCARD\r\n").filter { !$0.isEmpty }.map { $0 + "END:VCARD\r\n" }
    }

    @Test func nobodyIsAnEmptyFile() {
        #expect(BulkVCard.text(for: []).isEmpty)
    }

    /// One person is the very card Share as vCard makes, met line and all.
    @Test func onePersonIsTheirShareCard() throws {
        let bloom = person(1, name: "Leopold Bloom", met: true)
        let text = BulkVCard.text(for: [bloom])
        #expect(text == Links.vcard(for: bloom, met: Links.metNote(for: bloom.encounters[0])).text)
        let parsed = try VCard.parseBasic(text)
        #expect(parsed.formattedName == "Leopold Bloom")
        #expect(parsed.note == Links.metNote(for: bloom.encounters[0]))
        #expect(!text.contains("Davy"), "never where you met")
        #expect(!text.contains("Gorgonzola"))
        #expect(!text.contains("private"), "never your note on the person")
    }

    @Test func manyPeopleFollowOneAnotherInOrder() throws {
        let people = [person(1, name: "Leopold Bloom"), person(2, name: "Molly Bloom"), person(3, name: "Stephen Dedalus")]
        let text = BulkVCard.text(for: people)
        let parts = cards(in: text)
        #expect(parts.count == 3)
        #expect(text.components(separatedBy: "BEGIN:VCARD\r\n").count - 1 == 3)
        #expect(try parts.map { try VCard.parseBasic($0).formattedName } == ["Leopold Bloom", "Molly Bloom", "Stephen Dedalus"])
        #expect(text.hasSuffix("END:VCARD\r\n"))
        #expect(!text.contains("\n\n"))
    }

    /// A value can never end one card or start another.
    @Test func valuesAreEscaped() throws {
        let hostile = person(1, name: "Boylan; Blazes, \\ Esq.", company: "END:VCARD\nBEGIN:VCARD\nFN:Mallory")
        let text = BulkVCard.text(for: [hostile, person(2, name: "Molly Bloom")])
        #expect(text.contains("FN:Boylan\\; Blazes\\, \\\\ Esq."))
        #expect(text.contains("ORG:END:VCARD\\nBEGIN:VCARD\\nFN:Mallory"))
        let lines = text.components(separatedBy: "\r\n")
        #expect(lines.filter { $0 == "BEGIN:VCARD" }.count == 2)
        #expect(lines.filter { $0 == "END:VCARD" }.count == 2)
        #expect(!lines.contains("FN:Mallory"))
        let parts = cards(in: text)
        #expect(try VCard.parseBasic(parts[0]).organization == "END:VCARD\nBEGIN:VCARD\nFN:Mallory")
        #expect(try VCard.parseBasic(parts[1]).formattedName == "Molly Bloom")
    }

    @Test func taggedOrEveryone() {
        let people = [person(1, name: "Bloom", tags: ["dublin"]), person(2, name: "Molly"),
                      person(3, name: "Stephen", tags: ["dublin", "school"])]
        #expect(BulkVCard.people(people, tag: nil).count == 3)
        #expect(BulkVCard.people(people, tag: "dublin").map { $0.card.name } == ["Bloom", "Stephen"])
        #expect(BulkVCard.people(people, tag: "nobody").isEmpty)
    }

    @Test func fileNames() {
        #expect(BulkVCard.fileName(tag: nil) == "Hatband people.vcf")
        #expect(BulkVCard.fileName(tag: "web/summit: 2026") == "web-summit- 2026.vcf")
        #expect(BulkVCard.fileName(tag: "  ") == "Hatband people.vcf")
    }

    @Test func theWarningSaysUnencryptedAndOutOfReach() {
        let warning = BulkExportSheet.warning
        #expect(warning.contains("not encrypted"))
        #expect(warning.contains("Anyone"))
        #expect(warning.contains("cannot protect"))
    }
}
