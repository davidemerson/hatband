import Foundation

/// The `hatband://` URLs the widgets, the Live Activity and the intents open
/// the app with. `AppModel.handle(url:)` is the one place they are read, and
/// it waits for the owner to load before acting on one.
nonisolated enum DeepLink: Equatable, Sendable {
    /// The Card tab, with the persona whose id this is (lowercase hex)
    /// selected when there is one and it still exists.
    case show(persona: String?)
    /// The scan sheet over the Card tab.
    case scan

    var url: URL {
        var components = URLComponents()
        components.scheme = "hatband"
        switch self {
        case .show(let persona):
            components.host = "show"
            if let persona {
                components.queryItems = [URLQueryItem(name: "persona", value: persona)]
            }
        case .scan:
            components.host = "scan"
        }
        // Scheme, host and a hex query: nothing here can fail to form a URL.
        return components.url ?? URL(fileURLWithPath: "/")
    }
}
