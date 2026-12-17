import Foundation
import HatbandCore
import Testing
@testable import Hatband

struct WidgetFeedTests {
    /// A fresh temporary directory; never the real group container.
    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WidgetFeed-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static let work = "0102030405060708"
    private static let home = "1112131415161718"
    private static let club = "2122232425262728"

    private func entry(_ persona: String = WidgetFeedTests.work, label: String = "Work",
                       vector: String = "compact-two-channels", name: String? = "Leopold Bloom",
                       color: UInt8 = 4) throws -> WidgetFeed.Entry {
        WidgetFeed.Entry(persona: persona, label: label, url: try Vectors.url(vector), name: name, color: color)
    }

    private func single(url: String) -> WidgetFeed {
        let entry = WidgetFeed.Entry(persona: WidgetFeedTests.work, label: "Work", url: url, name: nil, color: 0)
        return WidgetFeed(cards: [entry], selected: entry.persona, pick: nil, writtenAt: Date())
    }

    private func compactFeed() throws -> WidgetFeed {
        let card = try entry()
        return WidgetFeed(cards: [card], selected: card.persona, pick: nil,
                          writtenAt: Date(timeIntervalSince1970: 1_800_000_000))
    }

    private func threePersonas() throws -> WidgetFeed {
        let cards = [
            try entry(WidgetFeedTests.work, label: "Work"),
            try entry(WidgetFeedTests.home, label: "Home", vector: "compact-name-only", name: nil, color: 2),
            try entry(WidgetFeedTests.club, label: "Club", vector: "compact-name-only", name: "Poldy", color: 7),
        ]
        return WidgetFeed(cards: cards, selected: WidgetFeedTests.home, pick: nil,
                          writtenAt: Date(timeIntervalSince1970: 1_800_000_000))
    }

    @Test func roundTripInTempDirectory() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(WidgetFeed.read(from: directory) == nil)
        let feed = try compactFeed()
        try feed.write(to: directory)
        #expect(FileManager.default.fileExists(atPath: WidgetFeed.fileURL(in: directory).path))
        let read = try #require(WidgetFeed.read(from: directory))
        #expect(read == feed)
        #expect(read.url == feed.url)
        #expect(read.name == "Leopold Bloom")
        #expect(read.color == 4)
        #expect(read.writtenAt == feed.writtenAt)

        var nameless = feed
        nameless.cards[0].name = nil
        try nameless.write(to: directory)
        #expect(WidgetFeed.read(from: directory) == nameless)
    }

    @Test func readRefusesFullCard() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let feed = single(url: try Vectors.url("typical-signed"))
        try feed.write(to: directory)
        #expect(FileManager.default.fileExists(atPath: WidgetFeed.fileURL(in: directory).path))
        #expect(WidgetFeed.read(from: directory) == nil)
    }

    @Test func readRefusesGarbage() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = WidgetFeed.fileURL(in: directory)
        try Data([0xFF, 0x00, 0x7B, 0x7D]).write(to: file)
        #expect(WidgetFeed.read(from: directory) == nil)
        try Data("{}".utf8).write(to: file)
        #expect(WidgetFeed.read(from: directory) == nil)
        let notACard = single(url: "https://hatband.link/#1NOTACARD")
        try notACard.write(to: directory)
        #expect(WidgetFeed.read(from: directory) == nil)
        #expect(WidgetFeed.read(from: nil) == nil)
    }

    @Test func removeDeletesFile() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try compactFeed().write(to: directory)
        let path = WidgetFeed.fileURL(in: directory).path
        #expect(FileManager.default.fileExists(atPath: path))
        WidgetFeed.remove(from: directory)
        #expect(!FileManager.default.fileExists(atPath: path))
        #expect(WidgetFeed.read(from: directory) == nil)
        // Removing twice, or from nowhere, is quiet.
        WidgetFeed.remove(from: directory)
        WidgetFeed.remove(from: nil)
    }

    @Test func writeSetsProtectionAndBackupExclusion() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try compactFeed().write(to: directory)
        let file = WidgetFeed.fileURL(in: directory)
        let values = try file.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
        // The simulator may not report a protection class; where it does,
        // it must be readable after the first unlock and no later.
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        let protection = attributes[.protectionKey]
        if let raw = (protection as? FileProtectionType)?.rawValue ?? (protection as? String) {
            #expect(raw == FileProtectionType.completeUntilFirstUserAuthentication.rawValue)
        }
    }

    /// Of the ten vectors only the two Lock Screen cards may feed the widget.
    @Test func readAcceptsOnlyCompactVectors() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var accepted: [String] = []
        for vector in try Vectors.all() {
            let name = try #require(vector["name"] as? String)
            let url = try #require(vector["url"] as? String)
            try single(url: url).write(to: directory)
            if WidgetFeed.read(from: directory) != nil {
                accepted.append(name)
            }
            #expect(try HB1.decode(url: url).isCompact == name.hasPrefix("compact-"), "\(name)")
        }
        #expect(accepted == ["compact-name-only", "compact-two-channels"])
    }

    /// Every persona's card goes in, each with its own name, colour and
    /// label, and they come back in order.
    @Test func multiplePersonasRoundTrip() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let feed = try threePersonas()
        try feed.write(to: directory)
        let read = try #require(WidgetFeed.read(from: directory))
        #expect(read == feed)
        #expect(read.cards.map(\.label) == ["Work", "Home", "Club"])
        #expect(read.cards.map(\.name) == ["Leopold Bloom", nil, "Poldy"])
        #expect(read.cards.map(\.color) == [4, 2, 7])
        // The app's selection is on show, field by field.
        #expect(read.current?.persona == WidgetFeedTests.home)
        #expect(read.name == nil)
        #expect(read.color == 2)
        #expect(read.url == (try Vectors.url("compact-name-only")))
        // Small: three compact cards and their labels, nothing more.
        let bytes = try Data(contentsOf: WidgetFeed.fileURL(in: directory)).count
        #expect(bytes < 2_048, "\(bytes) bytes")
    }

    /// One card that is not compact is dropped, not allowed to take the
    /// others with it; a file of nothing but such cards reads as off.
    @Test func readDropsOnlyTheCardsThatAreNotCompact() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var feed = try threePersonas()
        feed.cards[1].url = try Vectors.url("typical-signed")
        try feed.write(to: directory)
        let read = try #require(WidgetFeed.read(from: directory))
        #expect(read.cards.map(\.label) == ["Work", "Club"])
        // The selected one is gone, so the first stands in for it.
        #expect(read.current?.label == "Work")

        for index in feed.cards.indices {
            feed.cards[index].url = try Vectors.url("typical-signed")
        }
        try feed.write(to: directory)
        #expect(WidgetFeed.read(from: directory) == nil)
    }

    /// The switch button walks the cards from the one on show, and wraps.
    @Test func showingNextCycles() throws {
        let feed = try threePersonas()
        let first = feed.showingNext()
        #expect(first.current?.label == "Club")
        #expect(first.selected == WidgetFeedTests.home, "the app's selection is not the widget's to change")
        #expect(first.showingNext().current?.label == "Work")
        #expect(first.showingNext().showingNext().current?.label == "Home")

        let alone = try compactFeed()
        #expect(alone.showingNext() == alone)
    }

    /// The widget's pick survives the app writing again with the same
    /// selection; a new selection in the app, or the pick's persona going,
    /// takes the widget back to the app's card.
    @Test func writtenKeepsThePickOnlyWhileTheSelectionStands() throws {
        let previous = try threePersonas().showingNext()
        #expect(previous.pick == WidgetFeedTests.club)
        let date = Date(timeIntervalSince1970: 1_900_000_000)

        let same = WidgetFeed.written(cards: previous.cards, selected: WidgetFeedTests.home, previous: previous, at: date)
        #expect(same.pick == WidgetFeedTests.club)
        #expect(same.current?.label == "Club")
        #expect(same.writtenAt == date)

        let reselected = WidgetFeed.written(cards: previous.cards, selected: WidgetFeedTests.work, previous: previous, at: date)
        #expect(reselected.pick == nil)
        #expect(reselected.current?.label == "Work")

        let gone = WidgetFeed.written(cards: Array(previous.cards.prefix(2)), selected: WidgetFeedTests.home,
                                      previous: previous, at: date)
        #expect(gone.pick == nil)
        #expect(gone.current?.label == "Home")

        let fresh = WidgetFeed.written(cards: previous.cards, selected: WidgetFeedTests.home, previous: nil, at: date)
        #expect(fresh.pick == nil)
    }

    @Test func kindAndFileNameAreFixed() {
        #expect(WidgetFeed.kind == "link.hatband.card")
        #expect(WidgetFeed.fileName == "card-widget.json")
        #expect(AppGroup.id == "group.link.hatband")
    }
}
