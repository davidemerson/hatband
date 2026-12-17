import Foundation
import HatbandCore
import Testing
@testable import Hatband

/// Cards that are not Hatband's: a vCard or MECARD QR and a paper card,
/// edited as a `ForeignDraft`, screened as a scanned card is, and stored as
/// an unsigned HB1 card under a random id, trust `.unverified`.
struct ForeignDraftTests {
    private let id: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8]

    private func draft(_ payload: String) throws -> ForeignDraft {
        ForeignDraft(contact: try ForeignContact.parse(payload))
    }

    @Test func aVCardFillsTheFieldsAndTheRestBecomeOthers() throws {
        let draft = try draft("""
        BEGIN:VCARD
        VERSION:3.0
        FN:Leopold Bloom
        ORG:Freeman's Journal;Advertising
        TITLE:Canvasser
        X-PRONOUNS:he/him
        TEL;TYPE=CELL:+353 87 123 4567
        TEL;TYPE=WORK:+353 1 800 0000
        EMAIL:Bloom@Example.IE
        EMAIL:henry.flower@example.ie
        URL:https://example.org/~bloom
        URL:http://example.net
        NOTE:Met at Davy Byrne's\\nGorgonzola
        END:VCARD
        """)
        #expect(draft.name == "Leopold Bloom")
        #expect(draft.company == "Freeman's Journal")
        #expect(draft.pronouns == "he/him")
        #expect(draft.otherPhones == ["+353 1 800 0000"])
        #expect(draft.otherWebsites == ["http://example.net"])
        #expect(draft.withheld.isEmpty)

        let card = draft.card(personaID: id, issuedDay: 2438, limits: CardSource.vcardQR.limits)
        #expect(card.personaID == id)
        #expect(card.issuedDay == 2438)
        #expect(card.publicKey == nil && card.signature == nil && card.keyFingerprint == nil, "nothing signed or pinned")
        #expect(card.phone == "+353871234567", "normalised to E.164 as the profile editor stores it")
        #expect(card.email == "Bloom@example.ie", "the domain lowercased, as Normalize does")
        #expect(card.website == Website(address: "example.org/~bloom"))
        #expect(card.title == "Canvasser")
        #expect(card.custom == [
            CustomField(label: "Phone 2", value: "+35318000000", kind: .phone),
            CustomField(label: "Email 2", value: "henry.flower@example.ie", kind: .email),
            CustomField(label: "Website 2", value: "http://example.net", kind: .url),
            CustomField(label: "Note", value: "Met at Davy Byrne's\nGorgonzola", kind: .text),
        ])
        #expect(try HB1.decode(cbor: card.cbor.encoded) == card, "an unsigned card round-trips as HB1")
        let judged = draft.judged(limits: CardSource.vcardQR.limits)
        #expect(judged.messages[.otherWebsite(0)] == .warning("not encrypted"))
    }

    @Test func aMECARDReadsTheSameWay() throws {
        let draft = try draft("MECARD:N:Bloom,Molly;TEL:+353871234567;EMAIL:molly@example.ie;;")
        #expect(draft.name == "Molly Bloom")
        let card = draft.card(personaID: id, issuedDay: 1, limits: CardSource.vcardQR.limits)
        #expect(card.name == "Molly Bloom")
        #expect(card.phone == "+353871234567")
        #expect(card.email == "molly@example.ie")
    }

    /// What screening refuses stays in the field with the reason, for the
    /// reader to fix; it is never silently repaired or silently stored.
    @Test func aFieldThatFailsSaysWhyAndIsLeftOut() throws {
        var draft = ForeignDraft()
        draft.name = "Jane Doe"
        draft.phone = "07700 900123"
        draft.email = "not an address"
        draft.website = "javascript:alert(1)"
        let limits = CardSource.paperCard.limits
        let judged = draft.judged(limits: limits)
        #expect(judged.messages[.phone] == .problem("Start with + and the country code."))
        #expect(judged.messages[.email] != nil)
        #expect(judged.messages[.website] == .problem("javascript: links are not allowed."))
        let card = draft.card(personaID: id, issuedDay: 1, limits: limits)
        #expect(card.phone == nil && card.email == nil && card.website == nil)
        #expect(card.name == "Jane Doe")

        draft.phone = "+44 7700 900123"
        #expect(draft.card(personaID: id, issuedDay: 1, limits: limits).phone == "+447700900123", "fixed, it saves")
    }

    @Test func screeningWarnsAsItDoesForAHatbandCard() {
        var draft = ForeignDraft()
        draft.name = "Pаypal"  // a Cyrillic а
        let judged = draft.judged(limits: CardSource.vcardQR.limits)
        guard case .warning(let text)? = judged.messages[.name] else {
            Issue.record("expected a warning, got \(String(describing: judged.messages[.name]))")
            return
        }
        #expect(text.contains("mixed scripts"))
        #expect(judged.name == "Pаypal", "a warning keeps the value")
    }

    /// A bidi override or a zero-width joiner would ride along unseen in an
    /// editable field, so such a value is never put in one.
    @Test func hiddenCharactersAreWithheldNotShown() throws {
        let draft = try draft("""
        BEGIN:VCARD
        VERSION:2.1
        FN;ENCODING=QUOTED-PRINTABLE;CHARSET=UTF-8:Bloom=E2=80=AEmoolB
        TEL:+353871234567
        EMAIL:molly\u{200B}@example.ie
        END:VCARD
        """)
        #expect(draft.name.isEmpty)
        #expect(draft.email.isEmpty)
        #expect(draft.phone == "+353871234567")
        #expect(draft.withheld.count == 2)
        #expect(draft.withheld.first?.hasPrefix("Name: ") == true)
        let review = Review.make(foreign: draft, source: .vcardQR, people: [], personaID: id, issuedDay: 1)
        #expect(review.dropped == draft.withheld, "the review lists them under Left out")
    }

    @Test func nothingSaveableIsEmpty() {
        var draft = ForeignDraft()
        #expect(draft.judged(limits: .file).isEmpty)
        draft.phone = "555 1234"
        #expect(draft.judged(limits: .file).isEmpty, "a phone without a country code saves nothing")
        draft.company = "Gaiety Theatre"
        #expect(!draft.judged(limits: .file).isEmpty)
    }

    @Test func aPaperCardGuessOffersItsOtherReadings() {
        let guess = PaperCardGuess(lines: [
            PaperCardGuess.Line("Freeman's Journal", height: 18),
            PaperCardGuess.Line("Leopold Bloom", height: 30),
            PaperCardGuess.Line("Advertisement Canvasser", height: 14),
            PaperCardGuess.Line("Eccles Street Dublin", height: 11),
            PaperCardGuess.Line("T: +353 87 123 4567", height: 11),
            PaperCardGuess.Line("F: +353 1 800 0000", height: 11),
            PaperCardGuess.Line("henry.flower@freemansjournal.ie", height: 11),
        ])
        let draft = ForeignDraft(guess: guess)
        #expect(draft.name == "Leopold Bloom")
        #expect(draft.title == "Advertisement Canvasser")
        #expect(draft.company == "Freeman's Journal")
        #expect(draft.phone == "+353 87 123 4567")
        #expect(draft.otherPhones == ["+353 1 800 0000"], "the fax follows the phone")
        #expect(draft.email == "henry.flower@freemansjournal.ie")
        let names = draft.alternatives[.name] ?? []
        #expect(!names.contains("Leopold Bloom"), "the chosen reading is not offered again")
        #expect(names.contains("Eccles Street Dublin"))
        // The menu offers the first reading back once another was picked.
        var edited = draft
        edited.name = "Eccles Street Dublin"
        let offered = ReviewSheet.otherReadings(for: .name, current: edited.name, original: draft)
        #expect(offered.first == "Leopold Bloom")
        #expect(!offered.contains("Eccles Street Dublin"))
        #expect(ReviewSheet.otherReadings(for: .phone, current: "", original: draft).isEmpty)
    }

    @Test func theReviewSaysUnsignedAndNew() throws {
        let draft = try draft("MECARD:N:Bloom,Leopold;EMAIL:bloom@example.ie;;")
        let review = Review.make(foreign: draft, source: .vcardQR, people: [], personaID: id, issuedDay: 7)
        #expect(review.signature == .unsigned)
        #expect(review.outcome == .new)
        #expect(review.foreign == draft)
        #expect(review.card.personaID == id)
        #expect(review.items.map(\.id) == [CardFields.name, CardFields.email])
        #expect(review.items.allSatisfy { $0.included })
        #expect(CardSource.vcardQR.notSignedText == "Not signed — read from a contact QR code")
        #expect(CardSource.paperCard.notSignedText == "Not signed — read from a paper card")
        #expect(CardSource.scan.notSignedText == nil)
    }

    @Test func sourcesKeepTheirWireValuesAndMeaning() {
        #expect([CardSource.scan, .photo, .file, .link, .vcardQR, .paperCard].map(\.rawValue) == [0, 1, 2, 3, 4, 5])
        #expect(CardSource.vcardQR.isForeign && CardSource.paperCard.isForeign)
        #expect(![CardSource.scan, .photo, .file, .link].contains { $0.isForeign })
        #expect(CardSource.vcardQR.isInPerson && CardSource.paperCard.isInPerson, "location is offered, as for a scan")
        #expect(CardSource.vcardQR.limits.customValue == Limits.file.customValue)
        #expect(CardSource.scan.limits.customValue == Limits.qr.customValue)
    }

    @Test func linesAreReadTopToBottomThenLeftToRight() {
        typealias Observed = PaperCardLines.Observed
        let lines = PaperCardLines.lines([
            Observed(text: "bloom@example.ie", minX: 0.1, minY: 0.10, height: 0.05),
            Observed(text: "Leopold Bloom", minX: 0.1, minY: 0.70, height: 0.12),
            Observed(text: "+353 87 123 4567", minX: 0.55, minY: 0.205, height: 0.05),
            Observed(text: "Canvasser", minX: 0.1, minY: 0.20, height: 0.05),
            Observed(text: "   ", minX: 0.1, minY: 0.5, height: 0.05),
            Observed(text: "nan", minX: 0.1, minY: .nan, height: 0.05),
        ])
        #expect(lines.map(\.text) == ["Leopold Bloom", "Canvasser", "+353 87 123 4567", "bloom@example.ie"])
        #expect(lines.first?.height == 0.12)
    }
}

struct ScanPayloadTests {
    @Test func eachPayloadIsSortedWithAPlainSentence() throws {
        #expect(ScanPayload.classify(try Vectors.url("typical-signed")) == .hatband)
        guard case .contact(let contact) = ScanPayload.classify("BEGIN:VCARD\nVERSION:4.0\nFN:Molly Bloom\nEND:VCARD") else {
            Issue.record("a vCard is a contact")
            return
        }
        #expect(contact.name == "Molly Bloom")
        #expect(ScanPayload.classify("WIFI:S:Davy Byrne;T:WPA;P:gorgonzola;;") == .refused("That QR code is not a card."))
        #expect(ScanPayload.classify("https://example.org/") == .refused("That QR code is not a card."))
        #expect(ScanPayload.classify("BEGIN:VCARD\nVERSION:5.0\nFN:x\nEND:VCARD")
            == .refused("That contact card is vCard version 5.0, which Hatband cannot read."))
        #expect(ScanPayload.classify("BEGIN:VCARD\nVERSION:3.0\nEND:VCARD")
            == .refused("That contact card has nothing in it Hatband can keep."))
        #expect(ScanPayload.classify("BEGIN:VCARD\nFN:\u{1}x\nEND:VCARD")
            == .refused("That contact card holds characters no card may hold, so it was not read."))
        let huge = "BEGIN:VCARD\nFN:" + String(repeating: "a", count: ForeignContact.maxBytes) + "\nEND:VCARD"
        #expect(ScanPayload.classify(huge) == .refused("That contact card is too large to read."))
    }
}

struct UnverifiedCodecTests {
    private func unverified(source: CardSource) throws -> Person {
        var draft = ForeignDraft()
        draft.name = "Molly Bloom"
        draft.phone = "+353871234567"
        let review = Review.make(foreign: draft, source: source, people: [], personaID: [9, 8, 7, 6, 5, 4, 3, 2],
                                 issuedDay: 2438)
        return Merge.apply(existing: nil, review: review, fix: nil, label: "Gaiety", note: "", tags: ["opera"],
                           acceptNewKey: false, now: Date(timeIntervalSince1970: 1_800_000_000))
    }

    @Test func anUnverifiedPersonRoundTrips() throws {
        for (source, raw) in [(CardSource.vcardQR, UInt64(4)), (.paperCard, 5)] {
            let person = try unverified(source: source)
            let bytes = PersonCodec.encode(person)
            let root = try CBOR.decode(bytes)
            #expect(root[4]?.unsignedValue == 3, "trust .unverified is 3")
            #expect(root[5] == nil)
            #expect(root[11]?.unsignedValue == raw)
            #expect(root[2] == nil && root[3] == nil, "no key and no fingerprint")
            let decoded = try PersonCodec.decode(bytes)
            #expect(decoded == person)
            #expect(decoded.trust == .unverified)
            #expect(decoded.source == source)
            #expect(!decoded.card.isSigned)
        }
    }

    /// A body written before 1.1 holds only trust 0 to 2 and sources 0 to 3;
    /// it reads exactly as it did. One written by a later version with a
    /// value this one does not know is refused, never guessed at.
    @Test func olderBodiesStillDecodeAndUnknownValuesAreRefused() throws {
        let card = try Vectors.card("typical-signed")
        func body(trust: UInt64, source: UInt64) -> [UInt8] {
            CBOR.map([
                .unsigned(0): .unsigned(1),
                .unsigned(1): .bytes(card.cbor.encoded),
                .unsigned(4): .unsigned(trust),
                .unsigned(5): .bytes([UInt8](repeating: 7, count: 32)),
                .unsigned(6): .array([]),
                .unsigned(7): .text(""),
                .unsigned(9): .unsigned(1_700_000_000),
                .unsigned(10): .unsigned(1_700_000_000),
                .unsigned(11): .unsigned(source),
                .unsigned(12): .array([]),
            ]).encoded
        }
        let expected: [UInt64: Trust] = [0: .inPerson, 1: .byFile, 2: .keyChanged(previous: [UInt8](repeating: 7, count: 32))]
        for trust in UInt64(0)...2 {
            for source in UInt64(0)...3 {
                let person = try PersonCodec.decode(body(trust: trust, source: source))
                #expect(person.trust == expected[trust])
                #expect(person.source.rawValue == UInt8(source))
            }
        }
        #expect(try PersonCodec.decode(body(trust: 3, source: 4)).trust == .unverified)
        #expect(throws: CodecError.malformed) { try PersonCodec.decode(body(trust: 4, source: 0)) }
        #expect(throws: CodecError.malformed) { try PersonCodec.decode(body(trust: 0, source: 6)) }
    }
}

/// An unverified person and a signed card never merge, in either direction.
struct UnverifiedMergeTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func unverified(id: [UInt8], name: String = "Leopold Bloom", email: String = "bloom@example.ie") -> Person {
        var draft = ForeignDraft()
        draft.name = name
        draft.email = email
        let review = Review.make(foreign: draft, source: .paperCard, people: [], personaID: id, issuedDay: 2438)
        return Merge.apply(existing: nil, review: review, fix: nil, label: "", note: "", tags: [], acceptNewKey: false,
                           now: now)
    }

    @Test func aNewUnverifiedPersonPinsNothing() {
        let person = unverified(id: [1, 1, 1, 1, 1, 1, 1, 1])
        #expect(person.trust == .unverified)
        #expect(person.source == .paperCard)
        #expect(person.publicKey == nil && person.keyFingerprint == nil)
        #expect(person.card.name == "Leopold Bloom")
        #expect(person.cardBytes == person.card.cbor.encoded)
    }

    /// A Hatband card that names an unverified person's id, signed or not,
    /// full or compact, is refused rather than merged into them.
    @Test func aSignedCardNeverUpdatesAnUnverifiedPerson() throws {
        for name in ["typical-signed", "compact-name-only", "minimal"] {
            let card = try Vectors.card(name)
            let person = unverified(id: card.personaID)
            guard case .rejected = Merge.outcome(existing: person, incoming: card) else {
                Issue.record("\(name): expected .rejected, got \(Merge.outcome(existing: person, incoming: card))")
                continue
            }
            let review = Review.make(card: card, source: .scan, people: [person])
            guard case .rejected = review.outcome else {
                Issue.record("\(name): the review must refuse it too")
                continue
            }
        }
    }

    /// The other way: a card that is not Hatband's is always a person of its
    /// own, and never lands on someone already stored under its id.
    @Test func anUnverifiedCardNeverMergesIntoASignedPerson() throws {
        let card = try Vectors.card("typical-signed")
        let signed = Merge.apply(existing: nil, review: Review.make(card: card, source: .scan, people: []), fix: nil,
                                 label: "", note: "", tags: [], acceptNewKey: false, now: now)
        #expect(signed.trust == .inPerson)
        var draft = ForeignDraft()
        draft.name = card.name ?? "x"
        let colliding = draft.card(personaID: card.personaID, issuedDay: 1, limits: .file)
        guard case .rejected = Merge.outcome(existing: signed, incoming: colliding, source: .vcardQR) else {
            Issue.record("a foreign card must not merge into a signed person")
            return
        }
        guard case .rejected = Merge.outcome(existing: unverified(id: card.personaID), incoming: colliding, source: .paperCard) else {
            Issue.record("nor into another unverified one")
            return
        }
        #expect(Merge.outcome(existing: nil, incoming: colliding, source: .paperCard) == .new)
        var keyed = colliding
        keyed.publicKey = card.publicKey
        guard case .rejected = Merge.outcome(existing: nil, incoming: keyed, source: .vcardQR) else {
            Issue.record("a foreign card may carry no key")
            return
        }
    }

    /// A restore that merges a backup never lets an imported card replace an
    /// unverified person's: there is no key to vouch for it.
    @Test func aBackupMergeKeepsAnUnverifiedCard() throws {
        let card = try Vectors.card("typical-signed")
        let local = unverified(id: card.personaID)
        let imported = Merge.apply(existing: nil, review: Review.make(card: card, source: .scan, people: []), fix: nil,
                                   label: "Ormond", note: "", tags: [], acceptNewKey: false, now: now)
        let merged = BackupMerge.merge(local: local, imported: imported, now: now)
        #expect(merged.person.card == local.card)
        #expect(merged.person.trust == .unverified)
        #expect(merged.person.publicKey == nil)
    }

    @Test func lookalikesCrossTheLineOnly() throws {
        let card = try Vectors.card("typical-signed")
        let signed = Merge.apply(existing: nil, review: Review.make(card: card, source: .scan, people: []), fix: nil,
                                 label: "", note: "", tags: [], acceptNewKey: false, now: now)
        let sameName = unverified(id: [2, 2, 2, 2, 2, 2, 2, 2], name: card.name ?? "", email: "other@example.org")
        let stranger = unverified(id: [3, 3, 3, 3, 3, 3, 3, 3], name: "Blazes Boylan", email: "boylan@example.org")
        // A signed card looks for unverified people.
        let found = Merge.lookalikes(of: card, foreign: false, among: [signed, sameName, stranger])
        #expect(found.map(\.personaID) == [sameName.personaID])
        // An unverified card looks for signed people, by email too.
        var draft = ForeignDraft()
        draft.name = "L. Bloom"
        draft.email = (card.email ?? "").uppercased()
        let typed = draft.card(personaID: [4, 4, 4, 4, 4, 4, 4, 4], issuedDay: 1, limits: .file)
        let byEmail = Merge.lookalikes(of: typed, foreign: true, among: [signed, sameName, stranger])
        #expect(card.email == "henry.flower@example.ie", "the fixture must carry an email")
        #expect(byEmail.map(\.personaID) == [signed.personaID])
        #expect(ReviewSheet.lookalikeText(["Leopold Bloom"])
            == "Looks like Leopold Bloom, already in People. One of the two is not signed, so Hatband keeps them as separate people.")
    }

    @Test func aFreshIDAvoidsEveryStoredOne() {
        let taken = unverified(id: [5, 5, 5, 5, 5, 5, 5, 5])
        var draws: [[UInt8]] = [[5, 5, 5, 5, 5, 5, 5, 5], [5, 5, 5, 5, 5, 5, 5, 5], [6, 6, 6, 6, 6, 6, 6, 6]]
        let id = AppModel.unusedPersonID(among: [taken]) { draws.removeFirst() }
        #expect(id == [6, 6, 6, 6, 6, 6, 6, 6])
        #expect(AppModel.unusedPersonID(among: []).count == 8)
    }
}

/// Through the model: a contact card saved, then the same person's signed
/// Hatband card scanned, makes two people, with a hint between them.
@MainActor struct UnverifiedModelTests {
    private let issuedDay: UInt32 = 2438

    private func onboarded(name: String, email: String) async throws -> AppModel {
        var profile = Profile()
        profile.name = name
        profile.email = email
        let model = try AppModel.inMemory()
        await model.load()
        try model.finishOnboarding(profile: profile, appLock: false)
        return model
    }

    private func signedURL(from sharer: AppModel) throws -> String {
        let persona = try #require(sharer.personas.first)
        let card = CardBuilder.card(profile: sharer.profile, persona: persona, form: .fullQR, issuedDay: issuedDay)
        let key = try sharer.identity().personaSigningKey(index: persona.keyIndex)
        return HB1.url(for: try card.signed(with: key))
    }

    @Test func aContactCardAndASignedCardStayTwoPeople() async throws {
        let sharer = try await onboarded(name: "Leopold Bloom", email: "bloom@example.ie")
        let scanner = try await onboarded(name: "Henry Flower", email: "henry@flower.ie")

        let contact = try ForeignContact.parse("MECARD:N:Bloom,Leopold;EMAIL:bloom@example.ie;TEL:+353871234567;;")
        scanner.receive(foreign: ForeignDraft(contact: contact), source: .vcardQR)
        let typed = try #require(scanner.pendingReview)
        #expect(typed.foreign != nil)
        #expect(typed.outcome == .new)
        #expect(typed.card.issuedDay == scanner.issuedDay())
        try await scanner.save(typed, fix: nil, label: "Ormond", note: "", tags: [])
        let first = try #require(scanner.people.first)
        #expect(first.trust == .unverified)
        #expect(first.source == .vcardQR)

        try scanner.receive(text: try signedURL(from: sharer), source: .scan)
        let signed = try #require(scanner.pendingReview)
        #expect(signed.outcome == .new, "a signed card is never merged into the typed one")
        #expect(signed.lookalikes == ["Leopold Bloom"])
        try await scanner.save(signed, fix: nil, label: "", note: "", tags: [])
        #expect(scanner.people.count == 2)
        #expect(Set(scanner.people.map(\.trust)) == [.unverified, .inPerson])

        // And again, the other way round: a contact card for someone signed.
        scanner.receive(foreign: ForeignDraft(contact: contact), source: .vcardQR)
        let again = try #require(scanner.pendingReview)
        #expect(again.outcome == .new)
        #expect(again.lookalikes == ["Leopold Bloom"], "only the signed one is across the line")
        #expect(!scanner.people.contains { $0.personaID == again.card.personaID })
    }

    @Test func aForeignReviewSurvivesAStoreRoundTrip() async throws {
        let scanner = try await onboarded(name: "Henry Flower", email: "henry@flower.ie")
        var draft = ForeignDraft()
        draft.name = "Molly Bloom"
        draft.company = "Gaiety Theatre"
        scanner.receive(foreign: draft, source: .paperCard)
        try await scanner.save(try #require(scanner.pendingReview), fix: nil, label: "", note: "", tags: ["opera"])
        let stored = try #require(scanner.people.first)
        let reread = try PersonCodec.decode(PersonCodec.encode(stored))
        #expect(reread == stored)
        #expect(reread.source == .paperCard)
        #expect(PeopleView.subtitle(for: reread).text == "Gaiety Theatre")
    }

    @Test func aHatbandSourceIsNotTakenAsForeign() async throws {
        let scanner = try await onboarded(name: "Henry Flower", email: "henry@flower.ie")
        var draft = ForeignDraft()
        draft.name = "Molly Bloom"
        scanner.receive(foreign: draft, source: .scan)
        #expect(scanner.pendingReview == nil)
    }
}
