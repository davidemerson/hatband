import UIKit

/// Brightness while a QR is shown, and whether the screen is being captured.
/// Reads the foreground window scene's screen, never `UIScreen.main`.
@MainActor enum Screen {
    private static var saved: CGFloat?

    static func raiseBrightness() {
        guard let screen = foregroundScreen else { return }
        if saved == nil {
            saved = screen.brightness
        }
        screen.brightness = 1
    }

    static func restoreBrightness() {
        guard let previous = saved, let screen = foregroundScreen else { return }
        screen.brightness = previous
        // iOS drops a brightness write from a scene that has already left
        // the foreground. Forgetting the level then left the screen at full
        // after Hatband closed, and the next raise recorded full as the
        // level to return to, so it never came down again. The level is
        // forgotten only once the write has taken.
        if abs(screen.brightness - previous) < 0.01 {
            saved = nil
        }
    }

    static var isCaptured: Bool {
        foregroundScreen?.isCaptured ?? false
    }

    /// Every change of capture state, beginning with the state now.
    ///
    /// Polling on scene phase could not see this. Control Centre counts three,
    /// two, one *after* the app is active again, so `isCaptured` reads false at
    /// the only moment anything asked; and mirroring started from a Mac or an
    /// Apple TV never cycles the scene at all. Either way the code stayed on
    /// screen for the whole recording, which is not what the README promises.
    static func captureChanges() -> AsyncStream<Bool> {
        let (stream, continuation) = AsyncStream<Bool>.makeStream()
        let task = Task { @MainActor in
            continuation.yield(isCaptured)
            for await _ in NotificationCenter.default.notifications(named: UIScreen.capturedDidChangeNotification) {
                continuation.yield(isCaptured)
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    private static var foregroundScreen: UIScreen? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.screen
    }
}
