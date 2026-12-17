import Foundation

/// Event mode: the user names the event once, and every card saved while it
/// is on arrives at the review with that place and tag already filled in.
/// Both stay editable there; nothing is saved without the review's Save.
nonisolated enum EventMode {
    /// What the review sheet starts with.
    nonisolated struct Prefill: Equatable, Sendable {
        var label: String
        var tags: [String]

        static let none = Prefill(label: "", tags: [])
    }

    /// The event a name and tag describe, or nil when the name is blank. A
    /// blank tag is the name: the tag is how People finds the event's
    /// people again, so an event never goes without one by accident.
    static func event(label: String, tag: String) -> ActiveEvent? {
        let name = trim(label)
        guard !name.isEmpty else { return nil }
        let typedTag = trim(tag)
        return ActiveEvent(label: name, tag: typedTag.isEmpty ? name : typedTag)
    }

    /// The review's starting place and tags: the event's, or nothing.
    static func prefill(_ event: ActiveEvent?) -> Prefill {
        guard let event else { return .none }
        let tag = trim(event.tag)
        return Prefill(label: trim(event.label), tags: tag.isEmpty ? [] : [tag])
    }

    /// What the reader has typed over the prefill. A sheet that still holds
    /// exactly what event mode put there has nothing to lose, so Cancel
    /// closes it at once, as it does an untouched sheet outside an event.
    static func typed(label: String, tags: [String], over prefill: Prefill) -> (label: String, tags: [String]) {
        (label == prefill.label ? "" : label, tags == prefill.tags ? [] : tags)
    }

    private static func trim(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
