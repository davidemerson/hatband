import AppIntents
import Foundation

// The intents a control in the widget extension starts. Each is compiled into
// both the app and the widget extension, because a control names its intent
// by type; the system runs them in the app's process — an app-opening intent
// and a `LiveActivityIntent` both run there — so `perform` only ever hands
// the request to the app through `IntentHandler`. Not in the Messages
// extension, which has no controls.

/// What an intent asks of the app.
nonisolated enum IntentRequest: Equatable, Sendable {
    /// The Card tab, with this persona (lowercase hex) selected if given.
    case show(persona: String?)
    case scan
    /// The selected persona on the Lock Screen, for this many minutes or for
    /// the duration last chosen.
    case share(minutes: Int?)
    /// A Focus turned on with this persona, or off when nil.
    case focus(persona: String?)

    /// The URL that carries a request which only moves the UI. Those go
    /// through `AppModel.handle(url:)`, the same door a widget tap uses, so
    /// there is one place that knows what "show" and "scan" do.
    var deepLink: DeepLink? {
        switch self {
        case .show(let persona): .show(persona: persona)
        case .scan: .scan
        case .share, .focus: nil
        }
    }
}

/// An intent's failure as the sentence Shortcuts and Siri show.
nonisolated struct IntentFailure: LocalizedError, Equatable {
    var message: String
    var errorDescription: String? { message }

    static let openHatband = IntentFailure(message: String(localized: "Open Hatband and try again."))
}

/// The app's side of every intent. `HatbandApp` installs it at launch, which
/// is before any intent runs: an intent that needs the app launches it. Nil in
/// the widget extension, where these intents are only declared.
@MainActor enum IntentHandler {
    static var perform: (@MainActor (IntentRequest) async throws -> Void)?

    static func run(_ request: IntentRequest) async throws {
        guard let perform else { throw IntentFailure.openHatband }
        try await perform(request)
    }
}

/// Opens the scanner.
struct ScanCardIntent: AppIntent {
    static let title: LocalizedStringResource = "Scan a Card"
    static let description: IntentDescription? = IntentDescription("Opens Hatband's scanner to read someone's card.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    init() {}

    func perform() async throws -> some IntentResult {
        try await IntentHandler.run(.scan)
        return .result()
    }
}

/// How long the Lock Screen card stays up: the three lengths the Lock
/// Screen sheet offers.
enum ShareDuration: Int, AppEnum {
    case halfHour = 30
    case twoHours = 120
    case eightHours = 480

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Duration"
    static let caseDisplayRepresentations: [ShareDuration: DisplayRepresentation] = [
        .halfHour: "30 minutes",
        .twoHours: "2 hours",
        .eightHours: "8 hours",
    ]
}

/// Puts the selected persona's card on the Lock Screen without opening the
/// app. A `LiveActivityIntent`, so it may start the activity from the
/// background; it asks for the phone to be unlocked first, because the card
/// is built from a store that only opens then.
struct ShareOnLockScreenIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Share My Card on the Lock Screen"
    static let description: IntentDescription? = IntentDescription("Puts your Hatband card on the Lock Screen for others to scan.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "For", description: "How long the card stays up. Leave it empty for the length you chose last.")
    var duration: ShareDuration?

    init() {}

    init(duration: ShareDuration?) {
        self.duration = duration
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Share my card on the Lock Screen for \(\.$duration)")
    }

    func perform() async throws -> some IntentResult {
        try await IntentHandler.run(.share(minutes: duration?.rawValue))
        return .result()
    }
}
