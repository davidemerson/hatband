import StoreKit
import UIKit

/// The one file that may touch StoreKit, which `scripts/boundaries.txt` keeps
/// out of everywhere else.
///
/// Asking for a rating is all this does, and it is a one-way door: the system
/// puts up the prompt and hands the app nothing back. It reports neither
/// whether the prompt appeared nor what anyone said, so there is no answer to
/// store and nothing to collect, and `PrivacyInfo.xcprivacy` still declares
/// nothing. iOS decides whether to show it at all and allows at most three a
/// year, which is the real rate limit; the count below only decides when it is
/// worth asking iOS.
@MainActor enum RatingPrompt {
    /// Saved scans before asking. The third is the first point at which someone
    /// has used the app for the thing it is for rather than tried it once.
    static let savesBeforeAsking = 3

    /// Exactly one ask per launch, on the nth save and not after.
    ///
    /// Nothing persists the count. There is no key-value store to put it in --
    /// the boundary lint forbids the obvious one -- and the alternative is a
    /// second schema version for the store 1.0.0 wrote, which is a migration to
    /// decide when to show a dialogue. iOS remembers across launches already,
    /// so this does not have to.
    static func shouldAsk(saves: Int) -> Bool {
        saves == savesBeforeAsking
    }

    /// Hands the request to the foreground scene, if there is one. Silent when
    /// there is not: a save can complete while the app is going away, and that
    /// is not a reason to fail the save.
    static func ask() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) else { return }
        AppStore.requestReview(in: scene)
    }
}
