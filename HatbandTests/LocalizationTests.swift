import Foundation
import HatbandCore
import Testing
@testable import Hatband

/// The words that used to be glued together in code: counts, units and
/// dates now come from the string catalog and the platform's formatters,
/// so a translation is an edit to the catalog and not to the code.
struct LocalizationTests {
    /// The plural is the catalog's, not an `== 1` in code.
    @Test func channelCountsArePlural() {
        var profile = Profile()
        profile.phone = "+353871234567"
        profile.email = "bloom@example.ie"
        var persona = Persona(id: Array(repeating: 1, count: 8), label: "Work", keyIndex: 0)
        persona.channels = [.phone]
        #expect(PersonaListView.summary(persona, profile: profile) == "1 channel")
        persona.channels = [.phone, .email]
        #expect(PersonaListView.summary(persona, profile: profile) == "2 channels")
        persona.channels = []
        #expect(PersonaListView.summary(persona, profile: profile) == "0 channels")
    }

    @Test func anAliasNamesItself() {
        var persona = Persona(id: Array(repeating: 1, count: 8), label: "Henry", keyIndex: 0)
        persona.aliasProfile = Profile()
        #expect(PersonaListView.summary(persona, profile: Profile()) == "Alias")
        persona.aliasProfile?.name = "Henry Flower"
        #expect(PersonaListView.summary(persona, profile: Profile()) == "Alias: Henry Flower")
    }

    /// A fix's radius is a measurement in the reader's units: kilometres in
    /// Ireland, miles in the United States.
    @Test func aFixRadiusIsInTheReadersUnits() {
        let fix = Fix(latitude: 53.36, longitude: -6.27, accuracy: 1000)
        let irish = ReviewSheet.coordinateText(fix, locale: Locale(identifier: "en_IE"))
        #expect(irish.hasPrefix("53.36, -6.27"))
        #expect(irish.contains("km"))
        let american = ReviewSheet.coordinateText(fix, locale: Locale(identifier: "en_US"))
        #expect(american.contains("mi"))
        #expect(!american.contains("km"))
    }

    /// The Lock Screen lengths are durations the platform words.
    @Test func durationsAreWordedByThePlatform() {
        #expect(SharingSheet.durationText(30) == "30 minutes")
        #expect(SharingSheet.durationText(120) == "2 hours")
        #expect(SharingSheet.durationText(480) == "8 hours")
    }

    /// A card's issued day is a civil day: no time zone moves it.
    @Test func anIssuedDayIsTheSameDayEverywhere() {
        let bloomsday = UInt32(Day.number(year: 2026, month: 6, day: 16))
        let text = DayText.issued(bloomsday)
        #expect(text.contains("2026"))
        #expect(text.contains("16"))
        #expect(!text.contains("15"))
    }

    /// Two dates, one style each: how long ago for last met, and the
    /// abbreviated date everywhere else.
    @Test func oneDateStylePerContext() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(DayText.relative(now.addingTimeInterval(-86_400), now: now) == "yesterday")
        let abbreviated = DayText.abbreviated(now)
        #expect(abbreviated == now.formatted(date: .abbreviated, time: .omitted))
    }

    /// A sentence with a name in it is one string with a placeholder, and a
    /// card without a name says so in one word.
    @Test func sentencesTakeTheNameAsAPlaceholder() {
        #expect(PersonView.forgetTitle("Leopold Bloom") == "Forget Leopold Bloom?")
        #expect(PersonView.forgetTitle(nil) == "Forget this person?")
        #expect(PeopleView.forgotText("Molly") == "Forgot Molly.")
        #expect(PeopleView.forgotText(nil) == "Forgot a person.")
        var card = Card(personaID: Array(repeating: 2, count: 8), issuedDay: 0)
        #expect(card.displayName == "Unnamed")
        card.name = "Stephen Dedalus"
        #expect(card.displayName == "Stephen Dedalus")
    }

    /// A failed fetch is one sentence that names the host.
    @Test func aFailedFetchNamesTheHost() {
        #expect(PersonView.describe(ExplicitFetch.Error.status(404), host: "github.com") == "github.com answered 404.")
        #expect(PersonView.describe(ExplicitFetch.Error.noResponse, host: "github.com") == "No response from github.com.")
        #expect(PersonView.describe(CocoaError(.fileNoSuchFile), host: "github.com") == "github.com could not be reached.")
    }

    /// The app ships a compiled string catalog: the plural rules above come
    /// from it, and a translation will land beside it.
    @Test func theCatalogShips() {
        #expect(Bundle.main.url(forResource: "Localizable", withExtension: "stringsdict", subdirectory: nil,
                                localization: "en") != nil
                || Bundle.main.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil,
                                   localization: "en") != nil)
    }
}
