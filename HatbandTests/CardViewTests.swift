import Foundation
import HatbandCore
import SwiftUI
import Testing
@testable import Hatband

/// The screen is at full brightness only while the code is being read:
/// raised again on every return to the foreground, and given back on
/// leaving, on another tab, under a sheet or behind the privacy cover.
struct CardViewTests {
    /// A seed read that fails at launch leaves the card on "No identity".
    /// When a later activation reads it, the card must be built again, so the
    /// identity is part of what the card is rebuilt on.
    @MainActor @Test func theCardIsRebuiltWhenTheIdentityArrives() async throws {
        let model = try AppModel.inMemory()
        await model.load()
        var profile = Profile()
        profile.name = "Leopold Bloom"
        try model.finishOnboarding(profile: profile, appLock: false)
        let identity = try #require(model.signingIdentity)
        let ready = CardView.renderKey(model)

        model.signingIdentity = nil
        let missing = CardView.renderKey(model)
        #expect(missing != ready)
        #expect(missing.budget == ready.budget, "nothing about the card itself changed")

        model.signingIdentity = identity
        #expect(CardView.renderKey(model) == ready)
    }

    @Test func fullBrightnessOnlyWhileTheCodeIsBeingRead() {
        #expect(CardView.wantsFullBrightness(phase: .active, visible: true, covered: false, presenting: false))
    }

    /// Leaving the app passes through `.inactive`, the last phase in which
    /// iOS takes a brightness write. Waiting for `.background` left the
    /// screen at full after Hatband closed.
    @Test func leavingGivesTheScreenBackAtInactive() {
        #expect(!CardView.wantsFullBrightness(phase: .inactive, visible: true, covered: false, presenting: false))
        #expect(!CardView.wantsFullBrightness(phase: .background, visible: true, covered: false, presenting: false))
    }

    /// Scanning, the inspector, printing, a review: nothing over the code
    /// needs the screen at full.
    @Test func aSheetOverTheCardGivesTheScreenBack() {
        #expect(!CardView.wantsFullBrightness(phase: .active, visible: true, covered: false, presenting: true))
    }

    /// The privacy cover hides the code, so there is nothing to light.
    @Test func aCoveredCodeGivesTheScreenBack() {
        #expect(!CardView.wantsFullBrightness(phase: .active, visible: true, covered: true, presenting: false))
    }

    /// "Share as link" must hand the share sheet a `URL`. A string is shared
    /// as text, and the receiving app's data detectors linkify `hatband.link`
    /// and drop the fragment, so the recipient gets the bare site. Every card
    /// form has to survive `URL(string:)` byte for byte, including the 32 KB
    /// ceiling, whose URL runs past fifty thousand characters.
    @Test func everyCardURLSurvivesAsAURL() throws {
        for name in ["minimal", "compact-name-only", "typical-signed", "maximal-qr-signed",
                     "file-with-photo-and-key", "unicode-nfc"] {
            let text = try Vectors.url(name)
            let url = try #require(URL(string: text), "\(name) does not parse as a URL")
            #expect(url.absoluteString == text)
            #expect(url.scheme == "https")
            #expect(url.host() == HB1.host)
        }
    }

    /// The ceiling case, built rather than pinned: 32 KB of CBOR is Base32'd
    /// 8/5 into a fragment, and a URL has to carry all of it.
    @Test func theCeilingURLSurvivesTooAndIsEnormous() throws {
        let fragment = String(repeating: "A", count: (HB1.maxBytes * 8) / 5)
        let text = HB1.urlPrefix + String(HB1.formatTag) + fragment
        let url = try #require(URL(string: text))
        #expect(url.absoluteString == text)
        #expect(text.count > 52_000)
    }

    /// Without a file card the Share menu opened empty; it is disabled then.
    @Test func theShareMenuIsOffWithNothingToShare() throws {
        let persona = Persona(id: Array(repeating: 7, count: 8), label: "Work", keyIndex: 0)
        #expect(!CardView.canShare(nil, persona: persona))
        #expect(!CardView.canShare(CardView.Rendered(problem: "No identity"), persona: persona))
        let url = try #require(URL(string: try Vectors.url("typical-signed")))
        #expect(CardView.canShare(CardView.Rendered(fileURL: url), persona: persona))
        #expect(CardView.canShare(CardView.Rendered(fileBytes: [1]), persona: persona))
        #expect(!CardView.canShare(CardView.Rendered(fileBytes: [1]), persona: nil), "the file is named for the persona")
    }

    @Test func anotherTabGivesTheScreenBack() {
        for phase in [ScenePhase.active, .inactive, .background] {
            #expect(!CardView.wantsFullBrightness(phase: phase, visible: false, covered: false, presenting: false))
        }
    }
}
