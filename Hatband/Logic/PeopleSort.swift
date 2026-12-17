import Foundation

/// How the People list is ordered, grouped and filtered. Pure: the list
/// hands in what `AppModel.people(matching:)` found, newest first.
nonisolated enum PeopleSort {
    nonisolated enum Order: String, CaseIterable, Identifiable, Sendable {
        /// Most recently saved or edited first: the order search returns.
        case recent
        case name
        /// By company, then name; people without one last.
        case company
        /// Most recent meeting first; people never met last.
        case lastMet

        var id: String { rawValue }

        var title: String {
            switch self {
            case .recent: return String(localized: "Recent")
            case .name: return String(localized: "Name")
            case .company: return String(localized: "Company")
            case .lastMet: return String(localized: "Last met")
            }
        }
    }

    nonisolated enum Grouping: String, CaseIterable, Identifiable, Sendable {
        case none
        /// One section per tag; a person with two tags is in both.
        case tag
        case company
        /// One section per place a meeting was given, event mode's label
        /// among them; the most recent event first.
        case event

        var id: String { rawValue }

        var title: String {
            switch self {
            case .none: return String(localized: "No groups")
            case .tag: return String(localized: "Tag")
            case .company: return String(localized: "Company")
            case .event: return String(localized: "Event")
            }
        }
    }

    /// One section of the list. `title` is nil for the single ungrouped one.
    nonisolated struct Group: Identifiable, Equatable {
        let id: String
        let title: String?
        let people: [Person]
    }

    /// What the list shows when nobody is left to show.
    nonisolated enum Empty: Equatable {
        /// Somebody is shown.
        case none
        /// The search found nobody, filters or not.
        case search
        /// The search alone finds people; a filter hides every one of them.
        case filtered
    }

    /// The people with `tag`, and only those due when `dueOnly`.
    static func filtered(_ people: [Person], tag: String?, dueOnly: Bool, today: Date,
                         calendar: Calendar = .current) -> [Person] {
        people.filter { person in
            (tag.map { person.tags.contains($0) } ?? true)
                && (!dueOnly || isDue(person, today: today, calendar: calendar))
        }
    }

    /// A follow-up on or before `today`'s day.
    static func isDue(_ person: Person, today: Date, calendar: Calendar = .current) -> Bool {
        guard let followUp = person.followUp else { return false }
        return calendar.startOfDay(for: followUp) <= calendar.startOfDay(for: today)
    }

    static func emptyState(searched: [Person], shown: [Person]) -> Empty {
        guard shown.isEmpty else { return .none }
        return searched.isEmpty ? .search : .filtered
    }

    /// Stable: people who tie keep the order they came in, which is newest
    /// first.
    static func sorted(_ people: [Person], by order: Order) -> [Person] {
        let indexed = Array(people.enumerated())
        func stable(_ a: (offset: Int, element: Person), _ b: (offset: Int, element: Person),
                    _ ascending: (Person, Person) -> Bool?) -> Bool {
            ascending(a.element, b.element) ?? (a.offset < b.offset)
        }
        switch order {
        case .recent:
            return people
        case .name:
            return indexed.sorted { stable($0, $1, byName) }.map(\.element)
        case .company:
            return indexed.sorted { a, b in
                stable(a, b) { x, y in
                    compareOptionalText(x.card.company, y.card.company) ?? byName(x, y)
                }
            }.map(\.element)
        case .lastMet:
            return indexed.sorted { a, b in
                stable(a, b) { x, y in
                    switch (lastMet(x), lastMet(y)) {
                    case let (left?, right?) where left != right: return left > right
                    case (.some, nil): return true
                    case (nil, .some): return false
                    default: return nil
                    }
                }
            }.map(\.element)
        }
    }

    /// `people`, in the order given, cut into sections.
    static func grouped(_ people: [Person], by grouping: Grouping) -> [Group] {
        switch grouping {
        case .none:
            return people.isEmpty ? [] : [Group(id: "", title: nil, people: people)]
        case .tag:
            let keyed = sections(people) { $0.tags }
            let named = keyed.named.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            return finish(named, rest: keyed.rest, restTitle: String(localized: "No tag"))
        case .company:
            let keyed = sections(people) { person in person.card.company.map { [$0] } ?? [] }
            let named = keyed.named.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            return finish(named, rest: keyed.rest, restTitle: String(localized: "No company"))
        case .event:
            let keyed = sections(people) { person in
                person.encounters.sorted { $0.date > $1.date }.map(\.label)
            }
            // The latest meeting at each place, so the event just held leads.
            var latest: [String: Date] = [:]
            for encounter in people.flatMap(\.encounters) {
                let key = fold(encounter.label)
                latest[key] = max(latest[key] ?? .distantPast, encounter.date)
            }
            let named = keyed.named.sorted { (latest[$0.key] ?? .distantPast) > (latest[$1.key] ?? .distantPast) }
            return finish(named, rest: keyed.rest, restTitle: String(localized: "No event"))
        }
    }

    /// The most recent meeting.
    static func lastMet(_ person: Person) -> Date? {
        person.encounters.map(\.date).max()
    }

    // MARK: - Private

    private struct Keyed {
        let key: String
        let title: String
        var people: [Person]
    }

    /// Each person under every key `keys` gives them, once per section;
    /// keys folded for case and accents, titled as first seen. Those with
    /// no key are `rest`.
    private static func sections(_ people: [Person],
                                 keys: (Person) -> [String]) -> (named: [Keyed], rest: [Person]) {
        var named: [Keyed] = []
        var index: [String: Int] = [:]
        var rest: [Person] = []
        for person in people {
            var placed = Set<String>()
            for raw in keys(person) {
                let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { continue }
                let key = fold(title)
                guard placed.insert(key).inserted else { continue }
                if let at = index[key] {
                    named[at].people.append(person)
                } else {
                    index[key] = named.count
                    named.append(Keyed(key: key, title: title, people: [person]))
                }
            }
            if placed.isEmpty {
                rest.append(person)
            }
        }
        return (named, rest)
    }

    private static func finish(_ named: [Keyed], rest: [Person], restTitle: String) -> [Group] {
        var groups = named.map { Group(id: "k:" + $0.key, title: $0.title, people: $0.people) }
        if !rest.isEmpty {
            groups.append(Group(id: "rest", title: restTitle, people: rest))
        }
        return groups
    }

    private static func fold(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Nil when the two tie.
    private static func compareOptionalText(_ a: String?, _ b: String?) -> Bool? {
        switch (a, b) {
        case let (left?, right?):
            let order = left.localizedStandardCompare(right)
            return order == .orderedSame ? nil : order == .orderedAscending
        case (.some, nil): return true
        case (nil, .some): return false
        case (nil, nil): return nil
        }
    }

    /// Named people alphabetically; the unnamed after them.
    private static func byName(_ a: Person, _ b: Person) -> Bool? {
        compareOptionalText(a.card.name, b.card.name)
    }
}
