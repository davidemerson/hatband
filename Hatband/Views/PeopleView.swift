import HatbandCore
import SwiftUI

/// The People list's sort and grouping, kept for the life of the app and
/// nowhere else: not in the owner blob, whose keys are spoken for, and
/// never in the defaults database, which the boundaries ban.
@MainActor @Observable final class PeopleArrangement {
    static let shared = PeopleArrangement()

    var order: PeopleSort.Order = .recent
    var grouping: PeopleSort.Grouping = .none
}

/// The people you have scanned: search, sort and groups, the Due and tag
/// filters, `+` rows, event mode, the vCard export, and the undo banner
/// after a Forget.
@MainActor struct PeopleView: View {
    @Environment(AppModel.self) private var model
    @Bindable private var arrangement = PeopleArrangement.shared
    @State private var query = ""
    @State private var tag: String?
    @State private var dueOnly = false
    @State private var startingEvent = false
    @State private var exporting = false

    init() {}

    var body: some View {
        if model.locked {
            LockedView()
        } else {
            NavigationStack(path: path) {
                content
                    .navigationTitle("People")
                    .navigationDestination(for: String.self) { id in
                        PersonView(personID: id)
                    }
                    .toolbar {
                        if !model.people.isEmpty {
                            ToolbarItem(placement: .topBarTrailing) {
                                toolbarMenu
                            }
                        }
                    }
                    .safeAreaInset(edge: .bottom) {
                        if let person = model.undo {
                            undoBanner(person)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .animation(.snappy, value: model.undo?.personaID)
                    // The banner appears where VoiceOver focus is not, and goes
                    // on its own: say it, and say that Undo is there.
                    .onChange(of: model.undo?.personaID) { _, forgotten in
                        if forgotten != nil, let person = model.undo {
                            AccessibilityNotification.Announcement(PeopleView.undoAnnouncement(person.card.name)).post()
                        }
                    }
                    .sensoryFeedback(.impact(weight: .medium), trigger: model.undo?.personaID) { _, now in now != nil }
            }
            .sheet(isPresented: $startingEvent) {
                EventSheet()
                    .privacyCovered()
            }
            .sheet(isPresented: $exporting) {
                BulkExportSheet(tag: tag)
                    .privacyCovered()
            }
        }
    }

    @ViewBuilder private var content: some View {
        if model.people.isEmpty {
            ContentUnavailableView {
                Label("Nobody yet", systemImage: "person.2")
            } description: {
                Text("Scan a card and the person appears here.")
            } actions: {
                Button("Scan a Card") {
                    model.route.scan()
                }
                .buttonStyle(.glassProminent)
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.ground)
        } else {
            let searched = model.people(matching: query)
            let shown = PeopleSort.filtered(searched, tag: tag, dueOnly: dueOnly, today: Date())
            let groups = PeopleSort.grouped(PeopleSort.sorted(shown, by: arrangement.order), by: arrangement.grouping)
            List {
                if showsFilters {
                    filters
                }
                ForEach(groups) { group in
                    Section {
                        ForEach(group.people) { person in
                            NavigationLink(value: person.id) {
                                row(person)
                            }
                        }
                    } header: {
                        if let title = group.title {
                            Text(title)
                        }
                    }
                }
            }
            .grounded()
            .searchable(text: $query, prompt: "Name, company, tag, place")
            .overlay {
                empty(PeopleSort.emptyState(searched: searched, shown: shown))
            }
        }
    }

    /// Nobody to show: the search found nobody, or a filter hides everyone
    /// it found. Either way the way out is on screen.
    @ViewBuilder private func empty(_ state: PeopleSort.Empty) -> some View {
        switch state {
        case .none:
            EmptyView()
        case .search:
            VStack(spacing: 0) {
                ContentUnavailableView.search(text: query)
                if tag != nil || dueOnly {
                    clearFilterButton
                        .padding(.bottom, 40)
                }
            }
        case .filtered:
            ContentUnavailableView {
                if dueOnly && tag == nil {
                    Label("No follow-ups due", systemImage: "clock")
                } else {
                    Label("No one here", systemImage: "line.3.horizontal.decrease.circle")
                }
            } description: {
                if let tag {
                    Text("Nobody you found is tagged \(tag).")
                } else {
                    Text("Nobody you found has a follow-up due today or earlier.")
                }
            } actions: {
                clearFilterButton
            }
        }
    }

    private var clearFilterButton: some View {
        Button(PeopleView.clearFilterTitle(tag: tag != nil, due: dueOnly)) {
            tag = nil
            dueOnly = false
            AccessibilityNotification.Announcement(String(localized: "Filter cleared")).post()
        }
        .buttonStyle(.bordered)
    }

    /// Says which filter goes.
    nonisolated static func clearFilterTitle(tag: Bool, due: Bool) -> String {
        switch (tag, due) {
        case (true, false): return String(localized: "Clear Tag Filter")
        case (false, true): return String(localized: "Clear Due Filter")
        default: return String(localized: "Clear Filters")
        }
    }

    // MARK: - Toolbar

    private var toolbarMenu: some View {
        Menu {
            Picker(selection: $arrangement.order) {
                ForEach(PeopleSort.Order.allCases) { order in
                    Text(order.title).tag(order)
                }
            } label: {
                Label("Sort By", systemImage: "arrow.up.arrow.down")
            }
            .pickerStyle(.menu)
            Picker(selection: $arrangement.grouping) {
                ForEach(PeopleSort.Grouping.allCases) { grouping in
                    Text(grouping.title).tag(grouping)
                }
            } label: {
                Label("Group By", systemImage: "rectangle.3.group")
            }
            .pickerStyle(.menu)
            Divider()
            if let event = model.settings.activeEvent {
                Button {
                    EventActions.end(model)
                } label: {
                    Label("End Event Mode (\(event.label))", systemImage: "calendar.badge.minus")
                }
            } else {
                Button {
                    startingEvent = true
                } label: {
                    Label("Start Event Mode…", systemImage: "calendar.badge.plus")
                }
            }
            Button {
                exporting = true
            } label: {
                Label("Export as vCard File…", systemImage: "square.and.arrow.up")
            }
        } label: {
            Label("Sort, Group and Export", systemImage: "ellipsis.circle")
        }
    }

    // MARK: - Filters

    private var showsFilters: Bool {
        !model.tagNames.isEmpty || model.people.contains { $0.followUp != nil }
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                if model.people.contains(where: { $0.followUp != nil }) {
                    chip(on: dueOnly, systemImage: "clock") {
                        dueOnly.toggle()
                    } label: {
                        Text("Due")
                    }
                    .accessibilityLabel(Text("Due follow-ups"))
                }
                ForEach(model.tagNames, id: \.self) { name in
                    chip(on: tag == name, systemImage: nil) {
                        tag = tag == name ? nil : name
                    } label: {
                        Text(name)
                    }
                }
            }
        }
        .listRowSeparator(.hidden)
    }

    /// A checkmark, not a darker grey: greyscale left the two states 1.7:1
    /// apart, so a reader could strand themselves on an empty list with no
    /// idea a filter was why. The trait says the same thing to VoiceOver,
    /// which had nothing.
    private func chip(on: Bool, systemImage: String?, action: @escaping () -> Void,
                      @ViewBuilder label: () -> Text) -> some View {
        let text = label()
        return Button(action: action) {
            if on {
                Label { text } icon: { Image(systemName: "checkmark") }
            } else if let systemImage {
                Label { text } icon: { Image(systemName: systemImage) }
            } else {
                text
            }
        }
        .buttonStyle(.bordered)
        .tint(on ? Theme.ink : Theme.tertiary)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func row(_ person: Person) -> some View {
        PlusRow {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Theme.personaColor(person.card.color))
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(person.card.displayName)
                        .font(.body)
                    if person.card.flags.contains(.alias) {
                        Image(systemName: Theme.flower)
                            .foregroundStyle(Theme.tertiary)
                            .accessibilityLabel("Alias")
                    }
                    if person.trust == .unverified {
                        Text("Not signed")
                            .font(.caption2)
                            .foregroundStyle(Theme.warning)
                            .padding(.horizontal, 5)
                            .overlay(Capsule().stroke(Theme.warning, lineWidth: 1))
                            .accessibilityLabel(person.source.notSignedText ?? String(localized: "Not signed"))
                    }
                }
                subtitle(person)
                if let followUp = person.followUp {
                    followUpLine(followUp, due: PeopleSort.isDue(person, today: Date()))
                }
            }
        }
    }

    /// The follow-up day; a due one in the warning colour and said so in
    /// words, since colour alone says nothing to some readers.
    @ViewBuilder private func followUpLine(_ day: Date, due: Bool) -> some View {
        Group {
            if due {
                Label {
                    Text("Follow up, due \(DayText.abbreviated(day))")
                } icon: {
                    Image(systemName: "clock.badge.exclamationmark")
                }
                .foregroundStyle(Theme.warning)
            } else {
                Label {
                    Text("Follow up \(DayText.abbreviated(day))")
                } icon: {
                    Image(systemName: "clock")
                }
                .foregroundStyle(Theme.tertiary)
            }
        }
        .font(.caption)
    }

    /// The company in the caption face; a meeting is a timestamp, so mono.
    @ViewBuilder private func subtitle(_ person: Person) -> some View {
        let line = PeopleView.subtitle(for: person)
        if line.mono {
            Text(line.text)
                .font(Theme.mono)
                .foregroundStyle(Theme.tertiary)
        } else if !line.text.isEmpty {
            Text(line.text)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func undoBanner(_ person: Person) -> some View {
        HStack {
            Text(PeopleView.forgotText(person.card.name))
            Spacer()
            Button("Undo") {
                do {
                    try model.restoreForgotten()
                } catch {
                    model.error = AppError(error)
                }
            }
            .accessibilityLabel(Text("Undo, bring back \(person.card.displayName)"))
        }
        .padding()
        .background(Theme.secondary, in: RoundedRectangle(cornerRadius: Theme.radius))
        .padding()
    }

    private var path: Binding<[String]> {
        Binding(
            get: { model.route.person.map { [$0] } ?? [] },
            set: { model.route.person = $0.last })
    }

    /// A row's second line.
    nonisolated struct Subtitle: Equatable {
        let text: String
        /// A meeting line is a timestamp and is set in `Theme.mono`.
        let mono: Bool
    }

    /// Company, or the most recent meeting: "Met yesterday", with its place.
    /// Last met is the one date said as how long ago.
    nonisolated static func subtitle(for person: Person, now: Date = Date()) -> Subtitle {
        if let company = person.card.company {
            return Subtitle(text: company, mono: false)
        }
        guard let last = person.encounters.max(by: { $0.date < $1.date }) else {
            return Subtitle(text: "", mono: false)
        }
        let when = DayText.relative(last.date, now: now)
        return Subtitle(text: last.label.isEmpty
                        ? String(localized: "Met \(when)", comment: "When you last met; the date is relative, such as yesterday")
                        : String(localized: "Met \(when) · \(last.label)", comment: "When and where you last met"),
                        mono: true)
    }

    /// What VoiceOver hears when the banner appears.
    nonisolated static func undoAnnouncement(_ name: String?) -> String {
        String(localized: "\(forgotText(name)) Undo is at the bottom of the list.")
    }

    /// "Forgot Leopold Bloom.", or "Forgot a person." for a card with no name.
    nonisolated static func forgotText(_ name: String?) -> String {
        guard let name else { return String(localized: "Forgot a person.") }
        return String(localized: "Forgot \(name).")
    }
}
