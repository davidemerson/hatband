import Foundation
import HatbandCore
import Testing
@testable import Hatband

/// The intents, the deep links the widgets open, and the Focus filter's
/// choice of persona. Serialized because `IntentHandler.perform` is
/// process-wide: the host app installs its own model at launch, and each test
/// here swaps in an in-memory one and puts the host's back.
@MainActor @Suite(.serialized) struct IntentTests {
    private func onboarded() async throws -> AppModel {
        let model = try AppModel.inMemory()
        await model.load()
        var profile = Profile()
        profile.name = "Leopold Bloom"
        profile.email = "bloom@example.ie"
        try model.finishOnboarding(profile: profile, appLock: false)
        return model
    }

    /// Runs `body` with the intents pointed at `model`, then gives them back
    /// to the host app's.
    private func with(_ model: AppModel, _ body: () async throws -> Void) async rethrows {
        let host = IntentTarget.model
        IntentTarget.install(model)
        defer {
            if let host {
                IntentTarget.install(host)
            } else {
                IntentHandler.perform = nil
            }
        }
        try await body()
    }

    // MARK: - Deep links

    @Test func deepLinkURLs() {
        #expect(DeepLink.scan.url.absoluteString == "hatband://scan")
        #expect(DeepLink.show(persona: nil).url.absoluteString == "hatband://show")
        #expect(DeepLink.show(persona: "0a1b2c3d4e5f6071").url.absoluteString == "hatband://show?persona=0a1b2c3d4e5f6071")
    }

    /// What the widget opens, the app reads: a persona link selects that
    /// persona and shows the card; a scan link opens the scanner over it.
    @Test func deepLinksRouteThroughHandle() async throws {
        let model = try await onboarded()
        let first = try #require(model.personas.first)
        let second = try model.addPersona(label: "Work", alias: false)
        model.route.tab = .people
        model.route.sheet = .inspector

        model.handle(url: DeepLink.show(persona: Hex.string(second.id)).url)
        #expect(model.selectedPersonaID == second.id)
        #expect(model.settings.lastPersonaID == second.id)
        #expect(model.route.tab == .card)
        #expect(model.route.sheet == nil)

        model.handle(url: DeepLink.scan.url)
        #expect(model.route.tab == .card)
        #expect(model.route.sheet == .scan)
        #expect(model.selectedPersonaID == second.id)

        // A persona that is gone, or an id that is not hex, still shows the
        // card, on the persona already selected.
        model.route.sheet = .print
        model.handle(url: DeepLink.show(persona: "ffffffffffffffff").url)
        #expect(model.selectedPersonaID == second.id)
        #expect(model.route.sheet == nil)
        model.handle(url: DeepLink.show(persona: "not hex").url)
        #expect(model.selectedPersonaID == second.id)
        model.handle(url: DeepLink.show(persona: Hex.string(first.id)).url)
        #expect(model.selectedPersonaID == first.id)
        #expect(model.error == nil)
    }

    /// A link that arrives before the owner has loaded waits for it.
    @Test func deepLinkBeforeLoadWaits() async throws {
        let model = try AppModel.inMemory()
        model.handle(url: DeepLink.scan.url)
        #expect(model.route.sheet == nil)
        #expect(model.deferredOpen == .scheme(DeepLink.scan.url))
    }

    // MARK: - Intents

    @Test func requestsMapToLinksOrNot() {
        #expect(IntentRequest.scan.deepLink == .scan)
        #expect(IntentRequest.show(persona: nil).deepLink == .show(persona: nil))
        #expect(IntentRequest.show(persona: "0102030405060708").deepLink == .show(persona: "0102030405060708"))
        #expect(IntentRequest.share(minutes: 30).deepLink == nil)
        #expect(IntentRequest.focus(persona: nil).deepLink == nil)
    }

    @Test func scanIntentOpensTheScanner() async throws {
        let model = try await onboarded()
        model.route.tab = .settings
        try await with(model) {
            _ = try await ScanCardIntent().perform()
        }
        #expect(model.route.tab == .card)
        #expect(model.route.sheet == .scan)
    }

    @Test func showIntentSelectsThePersona() async throws {
        let model = try await onboarded()
        let work = try model.addPersona(label: "Work", alias: false)
        model.route.tab = .places
        try await with(model) {
            let entity = PersonaEntity(id: Hex.string(work.id), label: work.label)
            _ = try await ShowMyCardIntent(persona: entity).perform()
            #expect(model.selectedPersonaID == work.id)
            #expect(model.route.tab == .card)

            // No persona: the card on show stays.
            model.route.tab = .people
            _ = try await ShowMyCardIntent().perform()
            #expect(model.selectedPersonaID == work.id)
            #expect(model.route.tab == .card)
        }
    }

    /// The persona entities are the personas, by label, and nothing else:
    /// no person a scan saved is ever one.
    @Test func entitiesArePersonasOnly() async throws {
        let model = try await onboarded()
        let work = try model.addPersona(label: "Work", alias: true)
        try await with(model) {
            let all = try await PersonaQuery().suggestedEntities()
            #expect(all.map(\.label) == ["Personal", "Work"])
            #expect(all.map(\.id) == model.personas.map { Hex.string($0.id) })
            let found = try await PersonaQuery().entities(for: [Hex.string(work.id), "ffffffffffffffff"])
            #expect(found.map(\.label) == ["Work"])
        }
    }

    /// Sharing needs a card: before onboarding it refuses in a sentence,
    /// before ActivityKit is asked anything.
    @Test func shareBeforeOnboardingRefuses() async throws {
        let model = try AppModel.inMemory()
        await model.load()
        #expect(model.phase == .onboarding)
        await with(model) {
            await #expect(throws: IntentFailure.self) {
                _ = try await ShareOnLockScreenIntent(duration: .halfHour).perform()
            }
        }
        #expect(model.sharing == nil)
    }

    /// Without the app's handler (the widget extension) an intent says to
    /// open Hatband rather than doing nothing.
    @Test func noHandlerSaysOpenHatband() async throws {
        let saved = IntentHandler.perform
        IntentHandler.perform = nil
        defer { IntentHandler.perform = saved }
        await #expect(throws: IntentFailure.openHatband) {
            _ = try await ScanCardIntent().perform()
        }
    }

    @Test func shareDurationsAreTheSheets() {
        #expect(ShareDuration.allCases.map(\.rawValue) == [30, 120, 480])
    }

    // MARK: - Focus

    @Test func focusChoosesThePersona() {
        let a: [UInt8] = [1, 1, 1, 1, 1, 1, 1, 1]
        let b: [UInt8] = [2, 2, 2, 2, 2, 2, 2, 2]
        let gone: [UInt8] = [9, 9, 9, 9, 9, 9, 9, 9]
        #expect(FocusPersona.choose(focus: b, saved: a, personas: [a, b]) == b)
        #expect(FocusPersona.choose(focus: nil, saved: b, personas: [a, b]) == b, "Focus off: back to the saved one")
        #expect(FocusPersona.choose(focus: gone, saved: b, personas: [a, b]) == b, "a deleted persona is no choice")
        #expect(FocusPersona.choose(focus: nil, saved: gone, personas: [a, b]) == a)
        #expect(FocusPersona.choose(focus: nil, saved: nil, personas: [a, b]) == a)
        #expect(FocusPersona.choose(focus: a, saved: nil, personas: []) == nil)
    }

    /// A Focus shows its persona without saving it, and its end brings back
    /// the one the user chose; the widget follows both.
    @Test func focusFilterLendsTheCard() async throws {
        let model = try await onboarded()
        let personal = try #require(model.personas.first)
        let work = try model.addPersona(label: "Work", alias: false)
        let directory = try #require(model.widgetDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        model.settings.homeWidget = true
        model.refreshWidget()
        #expect(model.selectedPersonaID == personal.id)

        try await with(model) {
            let filter = PersonaFocusFilter()
            filter.persona = PersonaEntity(id: Hex.string(work.id), label: work.label)
            _ = try await filter.perform()
            #expect(model.selectedPersonaID == work.id)
            #expect(model.settings.lastPersonaID == personal.id, "a Focus lends the card; it does not save it")
            #expect(WidgetFeed.read(from: directory)?.current?.persona == Hex.string(work.id))

            _ = try await PersonaFocusFilter().perform()
            #expect(model.selectedPersonaID == personal.id)
            #expect(WidgetFeed.read(from: directory)?.current?.persona == Hex.string(personal.id))
        }
    }

    // MARK: - Countdown

    @Test func countdownNeverRunsBackwards() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let later = now.addingTimeInterval(600)
        #expect(Countdown.range(now: now, endsAt: later) == now...later)
        #expect(Countdown.range(now: later, endsAt: now) == now...now)
    }
}
