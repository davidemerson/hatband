import Foundation
import HatbandCore
import SwiftUI
import Testing
import UIKit
@testable import Hatband

/// The review asks for a location fix when Save is tapped with location on,
/// as the README and the location prompt say, and not before.
@MainActor struct ReviewLocationTimingTests {
    @Test func saveAsksOnceAndOnlyWhenChosen() async {
        var asked = 0
        let locate: @MainActor () async -> Fix? = {
            asked += 1
            return Fix(latitude: 53.35, longitude: -6.26, accuracy: 3000)
        }
        #expect(await ReviewSheet.fixForSave(useLocation: false, locate: locate) == nil)
        #expect(asked == 0)
        #expect(await ReviewSheet.fixForSave(useLocation: true, locate: locate) == Fix(latitude: 53.35, longitude: -6.26, accuracy: 3000))
        #expect(asked == 1)
    }

    /// An in-person card turns location on by default. The sheet used to
    /// start locating as it appeared, so the fix (and on first use the
    /// permission prompt) came before the reader had decided to save, even
    /// for a card they then cancelled.
    @Test func theSheetDoesNotLocateWhenItAppears() async throws {
        var asked = 0
        let original = ReviewSheet.meetingFix
        ReviewSheet.meetingFix = {
            asked += 1
            return nil
        }
        defer { ReviewSheet.meetingFix = original }
        let model = try AppModel.inMemory()
        for review in [Review.make(card: try Vectors.card("typical-signed"), source: .scan, people: []),
                       Review.make(card: try Vectors.card("compact-name-only"), source: .photo, people: [])] {
            #expect(review.source.isInPerson, "location starts on")
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.rootViewController = UIHostingController(rootView: ReviewSheet(review: review).environment(model))
            window.makeKeyAndVisible()
            try await Task.sleep(for: .milliseconds(600))
            window.isHidden = true
        }
        #expect(asked == 0)
    }
}
