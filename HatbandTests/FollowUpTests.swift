import Foundation
import HatbandCore
import Testing
@testable import Hatband

/// The follow-up date: PersonCodec key 14 in seconds, edited on the person
/// screen through `PersonEdits`, carried by an export merge.
struct FollowUpTests {
    private let when = Date(timeIntervalSince1970: 1_800_000_000)

    private func person(followUp: Date? = nil, note: String = "") -> Person {
        var card = Card(personaID: [1, 2, 3, 4, 5, 6, 7, 8], issuedDay: 2438)
        card.name = "Leopold Bloom"
        return Person(personaID: card.personaID, cardBytes: card.cbor.encoded, card: card, publicKey: nil,
                      keyFingerprint: nil, trust: .inPerson, source: .scan, tags: [], note: note, gpgKey: nil,
                      createdAt: when, updatedAt: when, encounters: [], followUp: followUp)
    }

    // MARK: - Codec

    @Test func key14RoundTripsInSeconds() throws {
        let due = Date(timeIntervalSince1970: 1_800_086_400)
        let bytes = PersonCodec.encode(person(followUp: due))
        let root = try CBOR.decode(bytes)
        #expect(root[14]?.unsignedValue == 1_800_086_400)
        let decoded = try PersonCodec.decode(bytes)
        #expect(decoded.followUp == due)
        #expect(decoded == person(followUp: due))
    }

    @Test func noFollowUpWritesNoKey14() throws {
        let root = try CBOR.decode(PersonCodec.encode(person()))
        #expect(root[14] == nil)
    }

    /// A body from before 1.1 has no key 14 and reads as no follow-up.
    @Test func olderBodiesDecodeWithout() throws {
        var root = try #require(CBOR.decode(PersonCodec.encode(person(followUp: when))).mapValue)
        root[.unsigned(14)] = nil
        let decoded = try PersonCodec.decode(CBOR.map(root).encoded)
        #expect(decoded.followUp == nil)
        #expect(decoded.card.name == "Leopold Bloom")
    }

    // MARK: - Edits

    @Test func setAndClearCommitOntoANewerCopy() {
        let base = person()
        var edited = base
        edited.followUp = when
        // A rescan behind the screen added a note.
        let current = person(note: "Rescanned")
        let set = PersonEdits.apply(from: base, to: edited, onto: current)
        #expect(set.followUp == when)
        #expect(set.note == "Rescanned")
        #expect(PersonEdits.apply(from: base, to: edited, onto: set) == set)

        var cleared = set
        cleared.followUp = nil
        #expect(PersonEdits.apply(from: set, to: cleared, onto: set).followUp == nil)
    }

    /// Untouched on the screen, a follow-up set elsewhere stays.
    @Test func anUntouchedFollowUpIsNotOverwritten() {
        let base = person()
        var edited = base
        edited.note = "typed"
        let current = person(followUp: when)
        #expect(PersonEdits.apply(from: base, to: edited, onto: current).followUp == when)
    }

    // MARK: - Day helpers

    @Test func theStoredValueIsTheStartOfTheDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let afternoon = Date(timeIntervalSince1970: 1_800_000_000.5)
        let day = PersonFollowUpSection.day(afternoon, calendar: calendar)
        #expect(day == calendar.startOfDay(for: afternoon))
        #expect(day.timeIntervalSince1970 == day.timeIntervalSince1970.rounded(.down))
        let tomorrow = PersonFollowUpSection.tomorrow(after: afternoon, calendar: calendar)
        #expect(calendar.dateComponents([.day], from: day, to: tomorrow).day == 1)
    }

    // MARK: - Export merge

    @Test func anImportFillsAnEmptyFollowUpOnly() {
        let now = when.addingTimeInterval(60)
        let imported = person(followUp: when)
        let filled = BackupMerge.merge(local: person(), imported: imported, now: now)
        #expect(filled.person.followUp == when)
        #expect(filled.changed)
        let mine = when.addingTimeInterval(86_400)
        let kept = BackupMerge.merge(local: person(followUp: mine), imported: imported, now: now)
        #expect(kept.person.followUp == mine)
    }
}
