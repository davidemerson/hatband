import Foundation
import SwiftUI
import WidgetKit

nonisolated struct ScanLauncherEntry: TimelineEntry {
    let date: Date
}

/// Nothing to read: the launcher looks the same always.
nonisolated struct ScanLauncherProvider: TimelineProvider {
    func placeholder(in context: Context) -> ScanLauncherEntry {
        ScanLauncherEntry(date: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (ScanLauncherEntry) -> Void) {
        completion(ScanLauncherEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ScanLauncherEntry>) -> Void) {
        completion(Timeline(entries: [ScanLauncherEntry(date: Date())], policy: .never))
    }
}

/// A Lock Screen widget that opens the scanner.
@MainActor struct ScanLauncher: Widget {
    static let kind = "link.hatband.scan"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ScanLauncher.kind, provider: ScanLauncherProvider()) { _ in
            ScanLauncherView()
        }
        .configurationDisplayName("Scan a Card")
        .description("Opens Hatband's scanner.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}

@MainActor struct ScanLauncherView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .accessoryRectangular:
                HStack(spacing: 8) {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.title2)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Scan a Card")
                            .font(.headline)
                            .widgetAccentable()
                        Text("Hatband")
                            .font(.caption)
                    }
                    Spacer(minLength: 0)
                }
            default:
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: "qrcode.viewfinder")
                        .font(.title2)
                        .widgetAccentable()
                }
            }
        }
        .containerBackground(for: .widget) {}
        .widgetURL(DeepLink.scan.url)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Scan a card with Hatband"))
    }
}
