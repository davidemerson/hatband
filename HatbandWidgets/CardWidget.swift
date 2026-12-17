import AppIntents
import CoreGraphics
import Foundation
import HatbandCore
import SwiftUI
import WidgetKit

/// One entry: the feed as read, or nil when the widget is off.
nonisolated struct CardEntry: TimelineEntry {
    let date: Date
    let feed: WidgetFeed?
}

/// Reads `card-widget.json` from the App Group container. Called off the
/// main actor by WidgetKit; one entry, reloaded when the app writes the feed
/// or the switch button is tapped.
nonisolated struct CardProvider: TimelineProvider {
    func placeholder(in context: Context) -> CardEntry {
        CardEntry(date: Date(), feed: CardProvider.sampleFeed())
    }

    func getSnapshot(in context: Context, completion: @escaping (CardEntry) -> Void) {
        completion(CardEntry(date: Date(), feed: WidgetFeed.read() ?? (context.isPreview ? CardProvider.sampleFeed() : nil)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CardEntry>) -> Void) {
        let entry = CardEntry(date: Date(), feed: WidgetFeed.read())
        completion(Timeline(entries: [entry], policy: .never))
    }

    /// A name-only compact card for the widget gallery.
    static func sampleFeed() -> WidgetFeed {
        var card = Card(personaID: [0, 0, 0, 0, 0, 0, 0, 0], issuedDay: 0)
        card.flags.insert(.compact)
        card.name = String(localized: "Your name")
        card.color = 1
        let entry = WidgetFeed.Entry(persona: "0000000000000000", label: String(localized: "Personal"),
                                     url: HB1.url(for: card), name: card.name, color: card.color)
        return WidgetFeed(cards: [entry], selected: entry.persona, pick: nil, writtenAt: Date())
    }
}

/// The Home Screen widget: the card on show as a compact QR on a white
/// panel. Small is the panel alone, and is the one StandBy shows; medium adds
/// the hat glyph, the name when shown, and a switch button when there is more
/// than one persona.
@MainActor struct CardWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetFeed.kind, provider: CardProvider()) { entry in
            CardWidgetView(entry: entry)
        }
        .configurationDisplayName("Your card")
        .description("Your Hatband card, ready to scan.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@MainActor struct CardWidgetView: View {
    let entry: CardEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let feed = entry.feed, let current = feed.current, let image = CardWidgetView.image(for: current) {
                switch family {
                case .systemSmall:
                    panel(image)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(CardWidgetView.spoken(current))
                default:
                    medium(feed: feed, current: current, image: image)
                }
            } else {
                off
            }
        }
        .containerBackground(Theme.ground, for: .widget)
        .widgetURL(DeepLink.show(persona: entry.feed?.current?.persona).url)
    }

    /// The QR on its white panel. The image keeps its own colours on a tinted
    /// Home Screen, so the code still scans.
    private func panel(_ image: CGImage) -> some View {
        RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
            .fill(Color.white)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.none)
                    .widgetAccentedRenderingMode(.fullColor)
                    .aspectRatio(1, contentMode: .fit)
                    .padding(6)
            }
    }

    private func medium(feed: WidgetFeed, current: WidgetFeed.Entry, image: CGImage) -> some View {
        HStack(alignment: .center, spacing: 12) {
            panel(image)
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: Theme.hat)
                        .font(.title3)
                        .foregroundStyle(Theme.personaColor(current.color))
                    if let name = current.name {
                        Text(name)
                            .font(.headline)
                            .foregroundStyle(Theme.ink)
                            .lineLimit(2)
                            .privacySensitive()
                    }
                    Text("Scan to get my card")
                        .font(.subheadline)
                        .foregroundStyle(Theme.tertiary)
                        .lineLimit(2)
                }
                // The QR is a decorative image and the hat glyph is unlabelled,
                // so without this the card read as "Scan to get my card" at best.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(CardWidgetView.spoken(current))
                if feed.cards.count > 1 {
                    switcher(current)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Shows the next persona's card. The extension only chooses between
    /// cards the app has already written; it cannot make one.
    private func switcher(_ current: WidgetFeed.Entry) -> some View {
        Button(intent: ShowNextPersonaIntent()) {
            Label(current.label, systemImage: "arrow.trianglehead.2.clockwise")
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .buttonStyle(.bordered)
        .tint(Theme.accent)
        .accessibilityLabel(Text("Switch card"))
        .accessibilityValue(Text(verbatim: current.label))
    }

    private var off: some View {
        HStack(spacing: 10) {
            Image(systemName: Theme.hat)
                .font(.title3)
                .foregroundStyle(Theme.tertiary)
                .accessibilityHidden(true)
            Text("Turn on the widget in Hatband settings")
                .font(.subheadline)
                .foregroundStyle(Theme.ink)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Hatband widget is off. Turn it on in Hatband settings."))
    }

    static func spoken(_ entry: WidgetFeed.Entry) -> String {
        if let name = entry.name {
            return String(localized: "\(name)'s Hatband card, as a QR code. Scan it to get the card.")
        }
        return String(localized: "A Hatband card, as a QR code. Scan it to get the card.")
    }

    /// The entry's URL at the Lock Screen version limit, or nil.
    nonisolated static func image(for entry: WidgetFeed.Entry) -> CGImage? {
        guard let code = CardQR.code(for: entry.url, form: .lockScreen) else { return nil }
        return BrandedQRImage.cgImage(code, pixelsPerModule: 4)
    }
}
