import Foundation

/// Which persona's card is on show while a Focus filter is in play. A Focus
/// lends the card rather than choosing it: the persona the user picked stays
/// saved, and comes back when the Focus ends.
nonisolated enum FocusPersona {
    /// The Focus's persona when it names one that still exists; otherwise the
    /// one the user saved; otherwise the first. Nil only with no personas.
    static func choose(focus: [UInt8]?, saved: [UInt8]?, personas: [[UInt8]]) -> [UInt8]? {
        if let focus, personas.contains(focus) {
            return focus
        }
        if let saved, personas.contains(saved) {
            return saved
        }
        return personas.first
    }
}
