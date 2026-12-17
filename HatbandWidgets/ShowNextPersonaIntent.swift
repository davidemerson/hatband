import AppIntents
import Foundation

/// The widget's switch button: the next persona's compact card, from the
/// cards the app wrote. Runs in the widget extension, which then redraws the
/// widget; the app's own selection is left alone until it next writes.
struct ShowNextPersonaIntent: AppIntent {
    static let title: LocalizedStringResource = "Show the Next Card"
    static let isDiscoverable = false

    init() {}

    func perform() async throws -> some IntentResult {
        if let feed = WidgetFeed.read() {
            try feed.showingNext().write()
        }
        return .result()
    }
}
