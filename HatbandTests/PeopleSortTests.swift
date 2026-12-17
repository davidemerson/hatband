import Foundation
import HatbandCore
import Testing
@testable import Hatband

/// The People list's sort, groups, Due filter and empty states.
struct PeopleSortTests {
    private let day: TimeInterval = 86_400
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Dublin")!
        return calendar
    }

    private func person(_ id: UInt8, name: String?, company: String? = nil, tags: [String] = [],
                        met: [(TimeInterval, String)] = [], followUp: Date? = nil) -> Person {
        var card = Card(personaID: [id, 0, 0, 0, 0, 0, 0, 1], issuedDay: 2438)
        card.name = name
        card.company = company
        let encounters = met.map { Encounter(id: UUID(), date: base.addingTimeInterval($0.0), fix: nil, label: $0.1, note: "") }
        return Person(personaID: card.personaID, cardBytes: card.cbor.encoded, card: card, publicKey: nil,
                      keyFingerprint: nil, trust: .inPerson, source: .scan, tags: tags, note: "", gpgKey: nil,
                      createdAt: base, updatedAt: base, encounters: encounters, followUp: followUp)
    }

    private func names(_ people: [Person]) -> [String] {
        people.map { $0.card.name ?? "-" }
    }

    // MARK: - Sort

    @Test func recentKeepsTheSearchOrder() {
        let list = [person(1, name: "Molly"), person(2, name: "Bloom"), person(3, name: "Stephen")]
        #expect(names(PeopleSort.sorted(list, by: .recent)) == ["Molly", "Bloom", "Stephen"])
    }

    @Test func nameIsAlphabeticalWithTheUnnamedLast() {
        let list = [person(1, name: "molly"), person(2, name: nil), person(3, name: "Bloom"),
                    person(4, name: "Stephen 10"), person(5, name: "Stephen 9")]
        #expect(names(PeopleSort.sorted(list, by: .name)) == ["Bloom", "molly", "Stephen 9", "Stephen 10", "-"])
    }

    @Test func companyThenNameWithNoCompanyLast() {
        let list = [person(1, name: "Molly"), person(2, name: "Bloom", company: "Freeman's Journal"),
                    person(3, name: "Hynes", company: "Freeman's Journal"), person(4, name: "Boylan", company: "Boylan & Co")]
        #expect(names(PeopleSort.sorted(list, by: .company)) == ["Boylan", "Bloom", "Hynes", "Molly"])
    }

    /// Ties keep the order they came in, which is newest first.
    @Test func lastMetNewestFirstNeverMetLastTiesStable() {
        let list = [person(1, name: "Never"), person(2, name: "Old", met: [(0, "")]),
                    person(3, name: "New", met: [(0, ""), (5 * day, "")]), person(4, name: "Also never"),
                    person(5, name: "Old too", met: [(0, "")])]
        #expect(names(PeopleSort.sorted(list, by: .lastMet)) == ["New", "Old", "Old too", "Never", "Also never"])
    }

    // MARK: - Groups

    @Test func ungroupedIsOneUntitledSectionOrNone() {
        #expect(PeopleSort.grouped([], by: .none).isEmpty)
        let groups = PeopleSort.grouped([person(1, name: "Molly")], by: .none)
        #expect(groups.count == 1)
        #expect(groups[0].title == nil)
    }

    /// A person with two tags is in both sections; the untagged come last.
    @Test func byTagAlphabeticalPersonInEachUntaggedLast() {
        let list = [person(1, name: "Bloom", tags: ["work", "dublin"]), person(2, name: "Molly"),
                    person(3, name: "Stephen", tags: ["dublin"])]
        let groups = PeopleSort.grouped(list, by: .tag)
        #expect(groups.map(\.title) == ["dublin", "work", "No tag"])
        #expect(names(groups[0].people) == ["Bloom", "Stephen"])
        #expect(names(groups[1].people) == ["Bloom"])
        #expect(names(groups[2].people) == ["Molly"])
        #expect(Set(groups.map(\.id)).count == groups.count)
    }

    /// Companies match without case or accents and are titled as first seen.
    @Test func byCompanyFoldsCaseAndAccents() {
        let list = [person(1, name: "Bloom", company: "Café Royal"), person(2, name: "Molly"),
                    person(3, name: "Boylan", company: "cafe royal"), person(4, name: "Hynes", company: "Abbey")]
        let groups = PeopleSort.grouped(list, by: .company)
        #expect(groups.map(\.title) == ["Abbey", "Café Royal", "No company"])
        #expect(names(groups[1].people) == ["Bloom", "Boylan"])
    }

    /// One section per place a meeting was given, the latest event first; a
    /// person met at two is in both, once each.
    @Test func byEventLatestFirst() {
        let list = [person(1, name: "Bloom", met: [(0, "Bloomsday"), (10 * day, "Web Summit"), (11 * day, "web summit")]),
                    person(2, name: "Molly", met: [(1 * day, "Bloomsday")]),
                    person(3, name: "Stephen", met: [(2 * day, "")]),
                    person(4, name: "Boylan")]
        let groups = PeopleSort.grouped(list, by: .event)
        #expect(groups.map(\.title) == ["web summit", "Bloomsday", "No event"])
        #expect(names(groups[0].people) == ["Bloom"])
        #expect(names(groups[1].people) == ["Bloom", "Molly"])
        #expect(names(groups[2].people) == ["Stephen", "Boylan"])
    }

    @Test func groupsKeepTheChosenSort() {
        let list = [person(1, name: "Stephen", tags: ["dublin"]), person(2, name: "Bloom", tags: ["dublin"])]
        let groups = PeopleSort.grouped(PeopleSort.sorted(list, by: .name), by: .tag)
        #expect(names(groups[0].people) == ["Bloom", "Stephen"])
    }

    // MARK: - Filters

    @Test func dueIsOnOrBeforeToday() {
        let today = base.addingTimeInterval(12 * 3600)
        let start = calendar.startOfDay(for: today)
        let yesterday = person(1, name: "Yesterday", followUp: start.addingTimeInterval(-day))
        let todays = person(2, name: "Today", followUp: start)
        let lateToday = person(3, name: "Late today", followUp: start.addingTimeInterval(day - 1))
        let tomorrow = person(4, name: "Tomorrow", followUp: start.addingTimeInterval(day))
        let none = person(5, name: "None")
        let list = [yesterday, todays, lateToday, tomorrow, none]
        #expect(list.map { PeopleSort.isDue($0, today: today, calendar: calendar) } == [true, true, true, false, false])
        #expect(names(PeopleSort.filtered(list, tag: nil, dueOnly: true, today: today, calendar: calendar))
            == ["Yesterday", "Today", "Late today"])
        #expect(PeopleSort.filtered(list, tag: nil, dueOnly: false, today: today, calendar: calendar).count == 5)
    }

    @Test func tagAndDueFiltersCombine() {
        let list = [person(1, name: "Bloom", tags: ["work"], followUp: base),
                    person(2, name: "Molly", tags: ["work"]),
                    person(3, name: "Stephen", followUp: base)]
        #expect(names(PeopleSort.filtered(list, tag: "work", dueOnly: false, today: base, calendar: calendar))
            == ["Bloom", "Molly"])
        #expect(names(PeopleSort.filtered(list, tag: "work", dueOnly: true, today: base, calendar: calendar)) == ["Bloom"])
    }

    /// Search found nobody: the search state. Search found people a filter
    /// hides: the state that offers to clear it.
    @Test func emptyStates() {
        let molly = person(1, name: "Molly")
        #expect(PeopleSort.emptyState(searched: [molly], shown: [molly]) == .none)
        #expect(PeopleSort.emptyState(searched: [], shown: []) == .search)
        #expect(PeopleSort.emptyState(searched: [molly], shown: []) == .filtered)
    }

    @Test func clearFilterSaysWhichGoes() {
        #expect(PeopleView.clearFilterTitle(tag: true, due: false) == "Clear tag filter")
        #expect(PeopleView.clearFilterTitle(tag: false, due: true) == "Clear Due filter")
        #expect(PeopleView.clearFilterTitle(tag: true, due: true) == "Clear filters")
    }
}
