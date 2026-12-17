import Foundation
import HatbandCore
import Testing
@testable import Hatband

/// The person screen keeps a snapshot of the person from when it appeared
/// and writes back only what was changed on it since. Anything stored
/// behind the screen meanwhile survives: a meeting and tags from a second
/// scan of the same card, a GPG key fetched from the screen itself.
@MainActor struct PersonEditsTests {
    private let day = Date(timeIntervalSince1970: 1_788_000_000)

    private func person(note: String = "", tags: [String] = [], gpgKey: [UInt8]? = nil,
                        encounters: [Encounter] = []) throws -> Person {
        let card = try Vectors.card("typical-signed")
        return Person(personaID: card.personaID, cardBytes: card.cbor.encoded, card: card, publicKey: card.publicKey,
                      keyFingerprint: nil, trust: .inPerson, source: .scan, tags: tags, note: note, gpgKey: gpgKey,
                      photo: nil, createdAt: day, updatedAt: day, encounters: encounters)
    }

    private func meeting(_ label: String, note: String = "") -> Encounter {
        Encounter(id: UUID(), date: day, fix: nil, label: label, note: note)
    }

    private func onboarded(name: String, email: String) async throws -> AppModel {
        var profile = Profile()
        profile.name = name
        profile.email = email
        let model = try AppModel.inMemory()
        await model.load()
        try model.finishOnboarding(profile: profile, appLock: false)
        return model
    }

    /// App bug 1. Person X open in People; the Card tab scans X again and
    /// saves a meeting and a tag; leaving the person screen committed its
    /// stale snapshot whole and deleted both.
    @Test func aRescanWhileThePersonIsOpenSurvivesLeaving() async throws {
        let sharer = try await onboarded(name: "Leopold Bloom", email: "bloom@example.ie")
        let scanner = try await onboarded(name: "Henry Flower", email: "henry@flower.ie")
        let persona = try #require(sharer.personas.first)
        let card = CardBuilder.card(profile: sharer.profile, persona: persona, form: .fullQR, issuedDay: 2438)
        let url = HB1.url(for: try card.signed(with: try sharer.identity().personaSigningKey(index: persona.keyIndex)))

        try scanner.receive(text: url, source: .scan)
        try await scanner.save(try #require(scanner.pendingReview), fix: nil, label: "Ormond", note: "", tags: ["pub"])

        // The person screen opens and takes its snapshot; a note is typed.
        let base = try #require(scanner.people.first)
        var edited = base
        edited.note = "sings"

        // Behind it, the same card is scanned again and saved.
        try scanner.receive(text: url, source: .scan)
        try await scanner.save(try #require(scanner.pendingReview), fix: nil, label: "Barney Kiernan's", note: "",
                               tags: ["dublin"])
        #expect(scanner.people.first?.encounters.count == 2)

        // Leaving the screen commits.
        let current = try #require(scanner.people.first)
        try scanner.update(PersonEdits.apply(from: base, to: edited, onto: current))

        let stored = try #require(scanner.people.first)
        #expect(stored.encounters.map(\.label) == ["Ormond", "Barney Kiernan's"], "the new meeting survives")
        #expect(stored.tags == ["pub", "dublin"], "the new tag survives")
        #expect(stored.note == "sings", "the screen's own edit lands")
    }

    /// Meetings merge by id: one deleted on the screen goes, one edited on
    /// the screen takes the edit, one added behind the screen stays.
    @Test func meetingsMergeByID() throws {
        let kept = meeting("Ormond")
        let deleted = meeting("Westland Row")
        let base = try person(encounters: [kept, deleted])
        var edited = base
        edited.encounters.removeAll { $0.id == deleted.id }
        edited.encounters[0].note = "the Siren"
        let added = meeting("Barney Kiernan's")
        let current = try person(encounters: [kept, deleted, added])

        let committed = PersonEdits.apply(from: base, to: edited, onto: current)
        #expect(committed.encounters.map(\.id) == [kept.id, added.id])
        #expect(committed.encounters[0].note == "the Siren")
    }

    /// Tags merge as edits: a removal on the screen removes, an addition
    /// appends, and a tag that arrived behind the screen stays.
    @Test func tagsMergeAsAdditionsAndRemovals() throws {
        let base = try person(tags: ["pub", "dublin"])
        var edited = base
        edited.tags = ["dublin", "ulysses"]
        let current = try person(tags: ["pub", "dublin", "1904"])

        let committed = PersonEdits.apply(from: base, to: edited, onto: current)
        #expect(committed.tags == ["dublin", "1904", "ulysses"])
    }

    /// The note is the screen's only when it was changed there.
    @Test func anUntouchedNoteKeepsTheCurrentOne() throws {
        let base = try person(note: "old")
        let current = try person(note: "newer")
        #expect(PersonEdits.apply(from: base, to: base, onto: current).note == "newer")
        var edited = base
        edited.note = "typed"
        #expect(PersonEdits.apply(from: base, to: edited, onto: current).note == "typed")
    }

    /// A GPG key fetched from the screen is stored behind its snapshot; the
    /// commit keeps it, and keeps the card and its timestamps as they are.
    @Test func committingKeepsWhatWasStoredBehindTheScreen() throws {
        let base = try person(note: "", tags: [])
        var edited = base
        edited.note = "met at the bar"
        edited.tags = ["dublin"]
        let current = try person(gpgKey: [0xC0, 0xFF, 0xEE])

        let committed = PersonEdits.apply(from: base, to: edited, onto: current)
        #expect(committed.gpgKey == [0xC0, 0xFF, 0xEE], "the fetched key survives the commit")
        #expect(committed.note == "met at the bar")
        #expect(committed.tags == ["dublin"])
        #expect(committed.cardBytes == current.cardBytes)
        #expect(committed.updatedAt == current.updatedAt)
    }

    /// Committing an untouched screen changes nothing, so `commit()` can
    /// compare and skip the write.
    @Test func committingAnUntouchedScreenIsANoOp() throws {
        let base = try person(note: "n", tags: ["a"], encounters: [meeting("Ormond")])
        var current = base
        current.tags.append("b")
        current.encounters.append(meeting("Kiernan's"))
        #expect(PersonEdits.apply(from: base, to: base, onto: current) == current)
    }

    /// Applying the same edits twice is applying them once, so the screen
    /// can rebase onto every newer copy of the person without doubling up.
    @Test func applyingTwiceIsApplyingOnce() throws {
        let gone = meeting("Westland Row")
        let base = try person(tags: ["pub"], encounters: [gone])
        var edited = base
        edited.tags = ["ulysses"]
        edited.encounters = []
        let current = try person(tags: ["pub", "1904"], encounters: [gone, meeting("Ormond")])
        let once = PersonEdits.apply(from: base, to: edited, onto: current)
        #expect(PersonEdits.apply(from: base, to: edited, onto: once) == once)
    }
}
