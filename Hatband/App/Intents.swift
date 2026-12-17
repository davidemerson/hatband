import AppIntents
import Foundation
import HatbandCore

// The app-only intents: showing a persona's card, the Focus filter, and the
// phrases Siri, Spotlight and the Action button offer. The two a control can
// start live in `Shared/Intents`. Personas are the only entity here; nothing
// about the people you have scanned is ever exposed to the system.

/// One of your own personas, by its label. Never a person you have scanned.
struct PersonaEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Persona"
    static let defaultQuery = PersonaQuery()

    /// The persona id as lowercase hex.
    var id: String
    var label: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(label)")
    }
}

/// The personas, read from the live model.
struct PersonaQuery: EntityQuery {
    init() {}

    func entities(for identifiers: [String]) async throws -> [PersonaEntity] {
        let all = await IntentTarget.personas()
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }

    func suggestedEntities() async throws -> [PersonaEntity] {
        await IntentTarget.personas()
    }
}

/// Opens the Card tab, on a given persona or the one already selected.
struct ShowMyCardIntent: AppIntent {
    static let title: LocalizedStringResource = "Show My Card"
    static let description: IntentDescription? = IntentDescription("Opens Hatband on your card, ready to be scanned.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter(title: "Persona", description: "The card to show. Leave it empty for the one already selected.")
    var persona: PersonaEntity?

    init() {}

    init(persona: PersonaEntity?) {
        self.persona = persona
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Show my \(\.$persona) card")
    }

    func perform() async throws -> some IntentResult {
        try await IntentHandler.run(.show(persona: persona?.id))
        return .result()
    }
}

/// A Focus filter: the persona whose card Hatband shows while that Focus is
/// on. When the Focus ends the system runs it again with no persona, and the
/// card goes back to the one you chose yourself.
struct PersonaFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Set Card"
    static let description: IntentDescription? = IntentDescription("Shows one persona's card while this Focus is on.")

    @Parameter(title: "Persona")
    var persona: PersonaEntity?

    init() {}

    var displayRepresentation: DisplayRepresentation {
        if let persona {
            return DisplayRepresentation(title: "\(persona.label)")
        }
        return DisplayRepresentation(title: "No persona")
    }

    func perform() async throws -> some IntentResult {
        try await IntentHandler.run(.focus(persona: persona?.id))
        return .result()
    }
}

/// The phrases. Each names the app, as Siri requires.
struct HatbandShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ShowMyCardIntent(),
            phrases: [
                "Show my \(.applicationName) card",
                "Show my \(\.$persona) card in \(.applicationName)",
                "Open my card in \(.applicationName)",
            ],
            shortTitle: "Show My Card",
            systemImageName: "qrcode")
        AppShortcut(
            intent: ScanCardIntent(),
            phrases: [
                "Scan a card with \(.applicationName)",
                "Scan a \(.applicationName) card",
            ],
            shortTitle: "Scan a Card",
            systemImageName: "qrcode.viewfinder")
        AppShortcut(
            intent: ShareOnLockScreenIntent(),
            phrases: [
                "Share my card with \(.applicationName)",
                "Put my \(.applicationName) card on the Lock Screen",
            ],
            shortTitle: "Share on Lock Screen",
            systemImageName: "lock.iphone")
    }
}

/// Connects the intents to the live model.
@MainActor enum IntentTarget {
    /// Set once by `HatbandApp`, before any intent can run.
    private(set) static var model: AppModel?

    static func install(_ model: AppModel) {
        self.model = model
        IntentHandler.perform = { [weak model] request in
            guard let model else { throw IntentFailure.openHatband }
            try await model.perform(request)
        }
    }

    /// The personas as entities; empty before onboarding.
    static func personas() async -> [PersonaEntity] {
        guard let model else { return [] }
        await model.loadForIntent()
        return model.personas.map { PersonaEntity(id: Hex.string($0.id), label: $0.label) }
    }
}

extension AppModel {
    /// An intent's request. Showing and scanning go through `handle(url:)`, as
    /// a widget tap does, and wait there for the owner to load; sharing and a
    /// Focus act at once, so they load first when the intent launched the app.
    func perform(_ request: IntentRequest) async throws {
        if let link = request.deepLink {
            handle(url: link.url)
            return
        }
        await loadForIntent()
        switch request {
        case .share(let minutes):
            guard phase == .ready, let persona = selectedPersona else {
                throw IntentFailure(message: String(localized: "Open Hatband and set up your card first."))
            }
            do {
                try await startSharing(persona: persona, minutes: minutes ?? settings.durationMinutes)
            } catch {
                throw IntentFailure(message: AppError(error).message)
            }
        case .focus(let persona):
            applyFocus(persona: persona.flatMap(Hex.bytes))
        case .show, .scan:
            break
        }
    }

    /// An intent can launch the app in the background, where no scene ever
    /// becomes active to load it. Shares a load already in flight, including
    /// one waiting for the phone to be unlocked.
    func loadForIntent() async {
        if phase == .loading || phase == .protectedDataUnavailable {
            await activate()
        }
    }

    /// Shows the Focus's persona, or the saved one when the Focus ends. The
    /// choice is not saved: `settings.lastPersonaID` stays the user's own.
    func applyFocus(persona: [UInt8]?) {
        guard phase == .ready else { return }
        let chosen = FocusPersona.choose(focus: persona, saved: settings.lastPersonaID, personas: personas.map(\.id))
        guard chosen != selectedPersonaID else { return }
        selectedPersonaID = chosen
        refreshFeeds()
    }

    /// The Focus filter in force now, if any. A launch during a Focus would
    /// otherwise show the saved persona until the Focus next changed.
    func applyCurrentFocus() async {
        guard let filter = try? await PersonaFocusFilter.current else { return }
        guard let persona = filter.persona else { return }
        applyFocus(persona: Hex.bytes(persona.id))
    }
}
