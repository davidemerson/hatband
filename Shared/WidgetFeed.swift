import Foundation
import HatbandCore

/// The only file allowed to name the App Group container, which the
/// boundaries lint enforces by the literal call below. Both feeds reach the
/// container through here rather than each naming it.
nonisolated enum AppGroup {
    static let id = "group.link.hatband"

    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)
    }
}

/// What the Home Screen widget draws: every persona's compact URL, its name
/// when the user shows it, and its colour, plus which one is on show. A JSON
/// file in the App Group container; never a preferences store.
///
/// Every persona rather than the selected one, so the widget's switch button
/// can change card without the app: the extension cannot sign, and a compact
/// card is unsigned by construction, so there is nothing for it to sign.
nonisolated struct WidgetFeed: Codable, Equatable {
    /// The widget kind string.
    static let kind = "link.hatband.card"
    static let fileName = "card-widget.json"

    static var container: URL? { AppGroup.container }

    nonisolated enum Failure: Error, Equatable {
        case noContainer
    }

    /// One persona's compact card.
    nonisolated struct Entry: Codable, Equatable, Sendable {
        /// The persona id as lowercase hex, as routes and activities carry it.
        var persona: String
        /// The persona's own label ("Work"), for the switch button.
        var label: String
        var url: String
        /// Nil when the user hides the name on the Lock Screen.
        var name: String?
        var color: UInt8
    }

    var cards: [Entry]
    /// The persona the app has selected.
    var selected: String
    /// The persona the widget's switch button moved to, if any. It holds
    /// until the app selects another persona.
    var pick: String?
    var writtenAt: Date

    /// The card on show: the widget's pick, else the app's selection, else
    /// the first.
    var current: Entry? {
        cards.first { $0.persona == pick } ?? cards.first { $0.persona == selected } ?? cards.first
    }

    /// The card on show, field by field. `read` never returns a feed with no
    /// cards, so the empty values are only ever seen on one built by hand.
    var url: String { current?.url ?? "" }
    var name: String? { current?.name }
    var color: UInt8 { current?.color ?? 0 }

    /// The feed after a tap on the switch button: the next card, wrapping.
    func showingNext() -> WidgetFeed {
        guard let current, let index = cards.firstIndex(of: current), cards.count > 1 else { return self }
        var next = self
        next.pick = cards[(index + 1) % cards.count].persona
        return next
    }

    /// The feed the app writes: the widget's pick carries over while the app's
    /// selection is the one it was made against and the persona still has a
    /// card. Selecting in the app takes the widget back.
    static func written(cards: [Entry], selected: String, previous: WidgetFeed?, at date: Date) -> WidgetFeed {
        var pick: String?
        if let previous, previous.selected == selected,
           let kept = previous.pick, cards.contains(where: { $0.persona == kept }) {
            pick = kept
        }
        return WidgetFeed(cards: cards, selected: selected, pick: pick, writtenAt: date)
    }

    static func fileURL(in directory: URL) -> URL {
        directory.appendingPathComponent(fileName, isDirectory: false)
    }

    /// Nil unless the file parses and at least one entry's URL decodes to a
    /// compact card; entries that do not are dropped.
    static func read(from directory: URL? = container) -> WidgetFeed? {
        guard let directory else { return nil }
        guard let data = try? Data(contentsOf: fileURL(in: directory)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard var feed = try? decoder.decode(WidgetFeed.self, from: data) else { return nil }
        feed.cards = feed.cards.filter(WidgetFeed.carriesCompactCard)
        return feed.cards.isEmpty ? nil : feed
    }

    static func carriesCompactCard(_ entry: Entry) -> Bool {
        guard let card = try? HB1.decode(url: entry.url) else { return false }
        return card.isCompact
    }

    /// Atomic, readable after the first unlock, excluded from backup. The app
    /// writes it, and so does the widget's switch button.
    func write(to directory: URL? = container) throws {
        guard let directory else { throw Failure.noContainer }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let data = try encoder.encode(self)
        var file = WidgetFeed.fileURL(in: directory)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try file.setResourceValues(values)
    }

    static func remove(from directory: URL? = container) {
        guard let directory else { return }
        try? FileManager.default.removeItem(at: fileURL(in: directory))
    }
}
