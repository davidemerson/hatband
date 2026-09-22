import Testing
@testable import Hatband

/// `RatingPrompt.ask()` itself is not testable: it hands the request to iOS and
/// is told nothing back, which is the point of it. What is testable is when the
/// app decides to ask, and that it asks once rather than on every save after
/// the third.
@MainActor struct RatingPromptTests {
    @Test func asksOnTheNthSaveAndNotBefore() {
        for saves in 0..<RatingPrompt.savesBeforeAsking {
            #expect(!RatingPrompt.shouldAsk(saves: saves), "asked after \(saves) saves")
        }
        #expect(RatingPrompt.shouldAsk(saves: RatingPrompt.savesBeforeAsking))
    }

    /// The guard is equality, not a threshold. A threshold would ask on every
    /// save from the third onwards, which is the version of this that people
    /// uninstall over.
    @Test func neverAsksTwice() {
        for saves in (RatingPrompt.savesBeforeAsking + 1)...(RatingPrompt.savesBeforeAsking + 20) {
            #expect(!RatingPrompt.shouldAsk(saves: saves), "asked again at \(saves) saves")
        }
    }

    @Test func asksLateEnoughToMeanSomething() {
        #expect(RatingPrompt.savesBeforeAsking >= 3, "asking on the first scan is asking a stranger")
    }
}
