import Foundation
import HatbandCore
import Testing
@testable import Hatband

/// Event mode: named once, kept as owner settings key 8, filled into every
/// review while on, and ended with one tap.
@MainActor struct EventModeTests {
    // MARK: - EventMode

    @Test func aBlankNameIsNoEventAndABlankTagIsTheName() {
        #expect(EventMode.event(label: "  ", tag: "summit") == nil)
        #expect(EventMode.event(label: " Web Summit ", tag: "") == ActiveEvent(label: "Web Summit", tag: "Web Summit"))
        #expect(EventMode.event(label: "Web Summit", tag: " websummit ")
            == ActiveEvent(label: "Web Summit", tag: "websummit"))
    }

    @Test func prefillIsThePlaceAndTheTag() {
        #expect(EventMode.prefill(nil) == .none)
        let event = ActiveEvent(label: "Bloomsday", tag: "bloomsday")
        #expect(EventMode.prefill(event) == EventMode.Prefill(label: "Bloomsday", tags: ["bloomsday"]))
        #expect(EventMode.prefill(ActiveEvent(label: "Bloomsday", tag: " ")).tags.isEmpty)
    }

    /// An untouched prefilled sheet has nothing to lose; typing over either
    /// half is an edit.
    @Test func onlyWhatIsTypedOverThePrefillCounts() {
        let prefill = EventMode.Prefill(label: "Bloomsday", tags: ["bloomsday"])
        let untouched = EventMode.typed(label: "Bloomsday", tags: ["bloomsday"], over: prefill)
        #expect(untouched.label.isEmpty)
        #expect(untouched.tags.isEmpty)
        #expect(!ReviewSheet.hasEdits(items: [], original: [], label: untouched.label, note: "", tagText: "",
                                      tags: untouched.tags, acceptNewKey: false, updateCard: true))
        let renamed = EventMode.typed(label: "Davy Byrne's", tags: ["bloomsday"], over: prefill)
        #expect(renamed.label == "Davy Byrne's")
        #expect(ReviewSheet.hasEdits(items: [], original: [], label: renamed.label, note: "", tagText: "",
                                     tags: renamed.tags, acceptNewKey: false, updateCard: true))
        let untagged = EventMode.typed(label: "Bloomsday", tags: [], over: prefill)
        #expect(untagged.label.isEmpty)
        #expect(untagged.tags.isEmpty, "removing the prefilled tag leaves an empty list, which saves nothing")
        let cleared = EventMode.typed(label: "", tags: ["bloomsday"], over: prefill)
        #expect(cleared.label.isEmpty)
        #expect(cleared.tags.isEmpty)
        #expect(EventMode.typed(label: "Somewhere", tags: ["x"], over: .none) == ("Somewhere", ["x"]))
    }

    // MARK: - Owner key 8

    @Test func key8RoundTrips() throws {
        var settings = Settings()
        settings.activeEvent = ActiveEvent(label: "Web Summit, Lisbon", tag: "websummit")
        let bytes = OwnerCodec.encode(profile: Profile(), personas: [], settings: settings)
        let raw = try #require(CBOR.decode(bytes)[3]?.mapValue)
        #expect(raw[.unsigned(8)] == .map([.unsigned(0): .text("Web Summit, Lisbon"), .unsigned(1): .text("websummit")]))
        let decoded = try OwnerCodec.decode(bytes)
        #expect(decoded.settings == settings)
        #expect(OwnerCodec.encode(profile: decoded.profile, personas: decoded.personas, settings: decoded.settings)
            == bytes)
    }

    @Test func noEventWritesNoKey8() throws {
        let bytes = OwnerCodec.encode(profile: Profile(), personas: [], settings: Settings())
        let raw = try #require(CBOR.decode(bytes)[3]?.mapValue)
        #expect(raw[.unsigned(8)] == nil)
    }

    /// A blob from before 1.1 has no key 8: no event. A key 8 this version
    /// cannot read is dropped and the rest of the owner still opens.
    @Test func olderAndOddKey8BlobsDecode() throws {
        var settings = Settings()
        settings.durationMinutes = 45
        let bytes = OwnerCodec.encode(profile: Profile(), personas: [], settings: settings)
        #expect(try OwnerCodec.decode(bytes).settings.activeEvent == nil)

        var root = try #require(CBOR.decode(bytes).mapValue)
        var raw = try #require(root[.unsigned(3)]?.mapValue)
        for odd: CBOR in [.text("Web Summit"), .map([.unsigned(1): .text("tag only")]), .array([])] {
            raw[.unsigned(8)] = odd
            root[.unsigned(3)] = .map(raw)
            let decoded = try OwnerCodec.decode(CBOR.map(root).encoded).settings
            #expect(decoded.activeEvent == nil)
            #expect(decoded.durationMinutes == 45)
        }
        raw[.unsigned(8)] = .map([.unsigned(0): .text("Label only"), .unsigned(7): .bool(true)])
        root[.unsigned(3)] = .map(raw)
        #expect(try OwnerCodec.decode(CBOR.map(root).encoded).settings.activeEvent
            == ActiveEvent(label: "Label only", tag: ""))
    }

    // MARK: - AppModel

    private func onboarded() async throws -> AppModel {
        var profile = Profile()
        profile.name = "Leopold Bloom"
        let model = try AppModel.inMemory()
        await model.load()
        try model.finishOnboarding(profile: profile, appLock: false)
        return model
    }

    private func storedSettings(_ model: AppModel) throws -> Settings {
        let record = try #require(try model.store?.owner())
        return try OwnerCodec.decode(Array(record.blob)).settings
    }

    @Test func startAndEndAreSaved() async throws {
        let model = try await onboarded()
        try model.startEvent(label: " Bloomsday ", tag: "")
        #expect(model.settings.activeEvent == ActiveEvent(label: "Bloomsday", tag: "Bloomsday"))
        #expect(try storedSettings(model).activeEvent == model.settings.activeEvent)
        try model.startEvent(label: "Bloomsday", tag: "1904")
        #expect(try storedSettings(model).activeEvent == ActiveEvent(label: "Bloomsday", tag: "1904"))
        try model.endEvent()
        #expect(model.settings.activeEvent == nil)
        #expect(try storedSettings(model).activeEvent == nil)
    }

    @Test func aBlankEventIsRefusedAndChangesNothing() async throws {
        let model = try await onboarded()
        try model.startEvent(label: "Bloomsday", tag: "")
        #expect(throws: AppError.self) {
            try model.startEvent(label: "   ", tag: "x")
        }
        #expect(model.settings.activeEvent?.label == "Bloomsday")
    }

    /// The meeting saved during an event carries what the sheet filled in,
    /// and ending the event leaves it there.
    @Test func aScanSavedDuringAnEventKeepsItsPlaceAndTag() async throws {
        let sharer = try await onboarded()
        let scanner = try await onboarded()
        try scanner.startEvent(label: "Bloomsday", tag: "bloomsday")
        let persona = try #require(sharer.personas.first)
        let card = CardBuilder.card(profile: sharer.profile, persona: persona, form: .fullQR, issuedDay: 2438)
        let signed = try card.signed(with: try sharer.identity().personaSigningKey(index: persona.keyIndex))
        try scanner.receive(text: HB1.url(for: signed), source: .scan)
        let review = try #require(scanner.pendingReview)
        let prefill = EventMode.prefill(scanner.settings.activeEvent)
        try await scanner.save(review, fix: nil, label: prefill.label, note: "", tags: prefill.tags)
        try scanner.endEvent()
        let person = try #require(scanner.people.first)
        #expect(person.tags == ["bloomsday"])
        #expect(person.encounters.map(\.label) == ["Bloomsday"])
    }
}
