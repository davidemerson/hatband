import CoreLocation
import HatbandCore
import MapKit
import SwiftUI

/// Where you met people: one circle per fixed meeting, sized by its
/// accuracy, over a map that loads nothing until this tab is chosen; and
/// a timeline grouped by day or by place.
@MainActor struct WhereView: View {
    nonisolated enum Grouping: String, CaseIterable, Identifiable {
        case day, place
        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var model
    @State private var position: MapCameraPosition = .automatic
    /// For the life of the view; nothing is stored.
    @State private var grouping: Grouping = .day
    /// The map grows with the text, so the timeline under it keeps its
    /// share of the screen at neither extreme.
    @ScaledMetric(relativeTo: .body) private var mapHeight: CGFloat = 280

    init() {}

    var body: some View {
        if model.locked {
            LockedView()
        } else if model.route.tab != .places {
            Color.clear
        } else {
            NavigationStack {
                content
                    .navigationTitle("Where")
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            groupingMenu
                        }
                    }
            }
        }
    }

    @ViewBuilder private var content: some View {
        let stops = WhereView.stops(in: model.people)
        if stops.isEmpty {
            ContentUnavailableView {
                Label("Nowhere yet", systemImage: "map")
            } description: {
                Text("Scan someone and the meeting lands here.")
            } actions: {
                Button("Scan a Card") {
                    model.route.scan()
                }
                .buttonStyle(.glassProminent)
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.ground)
        } else {
            VStack(spacing: 0) {
                if stops.contains(where: { $0.encounter.fix != nil }) {
                    map(stops)
                        .frame(height: min(mapHeight, 420))
                }
                timeline(stops)
            }
            .background(Theme.ground)
        }
    }

    private func map(_ stops: [Stop]) -> some View {
        Map(position: $position) {
            ForEach(WhereView.pins(of: stops)) { pin in
                MapCircle(center: pin.center, radius: pin.radius)
                    .foregroundStyle(Theme.accent.opacity(0.2))
                    .stroke(Theme.accent, lineWidth: 1)
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        // The circles say nothing to VoiceOver; the count says what they show.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(WhereView.mapSummary(stops)))
        .accessibilityAddTraits(.isImage)
    }

    private var groupingMenu: some View {
        Menu {
            Picker("Group Meetings By", selection: $grouping) {
                Text("Day").tag(Grouping.day)
                Text("Place").tag(Grouping.place)
            }
        } label: {
            Label("Group Meetings By", systemImage: "rectangle.3.group")
        }
        .accessibilityValue(grouping == .day ? Text("Day") : Text("Place"))
    }

    private func timeline(_ stops: [Stop]) -> some View {
        List {
            switch grouping {
            case .day:
                ForEach(WhereView.days(of: stops), id: \.day) { group in
                    Section {
                        ForEach(group.stops) { stop in
                            stopRow(stop, withDay: false)
                        }
                    } header: {
                        Text(group.day, format: .dateTime.weekday(.wide).day().month().year())
                    }
                }
            case .place:
                ForEach(WhereView.places(of: stops)) { group in
                    Section {
                        ForEach(group.stops) { stop in
                            stopRow(stop, withDay: true)
                        }
                    } header: {
                        if let label = group.label {
                            Text(label)
                        } else {
                            Text("No place named")
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .grounded()
    }

    /// Grouped by place, the row carries its day; grouped by day, its place.
    private func stopRow(_ stop: Stop, withDay: Bool) -> some View {
        Button {
            model.route.person = stop.person.id
            model.route.tab = .people
        } label: {
            PlusRow {
                VStack(alignment: .leading, spacing: 2) {
                    Text(stop.person.card.displayName)
                    HStack(spacing: 6) {
                        if withDay {
                            Text(DayText.abbreviated(stop.encounter.date))
                                .font(Theme.mono)
                                .foregroundStyle(Theme.tertiary)
                        }
                        Text(stop.encounter.date, style: .time)
                            .font(Theme.mono)
                            .foregroundStyle(Theme.tertiary)
                        if !withDay, !stop.encounter.label.isEmpty {
                            Text(stop.encounter.label)
                        }
                        if stop.encounter.fix == nil {
                            Text("no location")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
        .tint(Theme.ink)
    }

    // MARK: - Data

    nonisolated struct Stop: Identifiable {
        let person: Person
        let encounter: Encounter
        var id: UUID { encounter.id }
    }

    nonisolated struct DayGroup {
        let day: Date
        let stops: [Stop]
    }

    /// The meetings given one place name, matched without case or accents
    /// and titled as most recently typed. `label` nil collects the meetings
    /// given none.
    nonisolated struct PlaceGroup: Identifiable {
        let id: String
        let label: String?
        let stops: [Stop]
    }

    /// One circle per fixed meeting, the radius its accuracy in metres.
    nonisolated struct Pin: Identifiable {
        let id: UUID
        let center: CLLocationCoordinate2D
        let radius: CLLocationDistance
    }

    nonisolated static func pins(of stops: [Stop]) -> [Pin] {
        var pins: [Pin] = []
        for stop in stops {
            guard let fix = stop.encounter.fix else { continue }
            pins.append(Pin(id: stop.id, center: coordinate(of: fix), radius: Double(max(fix.accuracyMetres, 1))))
        }
        return pins
    }

    /// Every meeting, newest first.
    nonisolated static func stops(in people: [Person]) -> [Stop] {
        var stops: [Stop] = []
        for person in people {
            for encounter in person.encounters {
                stops.append(Stop(person: person, encounter: encounter))
            }
        }
        return stops.sorted { $0.encounter.date > $1.encounter.date }
    }

    nonisolated static func days(of stops: [Stop]) -> [DayGroup] {
        let calendar = Calendar.current
        var groups: [DayGroup] = []
        for stop in stops {
            let day = calendar.startOfDay(for: stop.encounter.date)
            if let index = groups.firstIndex(where: { $0.day == day }) {
                groups[index] = DayGroup(day: day, stops: groups[index].stops + [stop])
            } else {
                groups.append(DayGroup(day: day, stops: [stop]))
            }
        }
        return groups
    }

    /// Newest place first, as `stops` comes; unnamed meetings last.
    nonisolated static func places(of stops: [Stop]) -> [PlaceGroup] {
        var named: [(key: String, label: String, stops: [Stop])] = []
        var index: [String: Int] = [:]
        var unnamed: [Stop] = []
        for stop in stops {
            let label = stop.encounter.label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty else {
                unnamed.append(stop)
                continue
            }
            let key = label.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            if let at = index[key] {
                named[at].stops.append(stop)
            } else {
                index[key] = named.count
                named.append((key, label, [stop]))
            }
        }
        var groups = named.map { PlaceGroup(id: "k:" + $0.key, label: $0.label, stops: $0.stops) }
        if !unnamed.isEmpty {
            groups.append(PlaceGroup(id: "unnamed", label: nil, stops: unnamed))
        }
        return groups
    }

    /// What VoiceOver hears for the map: the meetings it shows, and in how
    /// many places, a place being one rounded position.
    nonisolated static func mapSummary(_ stops: [Stop]) -> String {
        let fixed = stops.compactMap { $0.encounter.fix }
        let places = Set(fixed.map { [$0.latitudeHundredths, $0.longitudeHundredths] }).count
        return String(localized: "Map: \(fixed.count) meetings in \(places) places",
                      comment: "Plural twice: meetings, then the places they were in")
    }

    nonisolated static func coordinate(of fix: Fix) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: Double(fix.latitudeHundredths) / 100,
                               longitude: Double(fix.longitudeHundredths) / 100)
    }
}
