import Foundation

/// What the person screen writes back. The screen edits a copy of the
/// person taken when editing began (`base`); by the time it commits, the
/// model's copy (`current`) may have moved on: a second scan of the same
/// card added a meeting and tags, a GPG key was fetched, a newer card was
/// merged. Writing the copy whole undid all of that. Only what changed
/// between `base` and `edited` is applied, and only to the four things the
/// screen edits: the note, the tags, the meetings and the follow-up date.
nonisolated enum PersonEdits {
    /// `current` with the screen's edits on it. Idempotent: applying the
    /// same edits to the result again changes nothing, so the screen can
    /// rebase onto every newer copy of the person.
    static func apply(from base: Person, to edited: Person, onto current: Person) -> Person {
        var candidate = current
        if edited.note != base.note {
            candidate.note = edited.note
        }
        if edited.followUp != base.followUp {
            candidate.followUp = edited.followUp
        }
        candidate.tags = tags(from: base.tags, to: edited.tags, onto: current.tags)
        candidate.encounters = encounters(from: base.encounters, to: edited.encounters, onto: current.encounters)
        return candidate
    }

    /// A tag removed on the screen goes; one added there is appended; the
    /// rest keep their order in `current`.
    static func tags(from base: [String], to edited: [String], onto current: [String]) -> [String] {
        let removed = Set(base).subtracting(edited)
        var result = current.filter { !removed.contains($0) }
        for tag in edited where !base.contains(tag) && !result.contains(tag) {
            result.append(tag)
        }
        return result
    }

    /// By id: a meeting deleted on the screen goes, one edited there takes
    /// the edit, and one that arrived behind the screen stays.
    static func encounters(from base: [Encounter], to edited: [Encounter], onto current: [Encounter]) -> [Encounter] {
        let before = Dictionary(base.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let after = Dictionary(edited.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [Encounter] = []
        for encounter in current {
            if let was = before[encounter.id] {
                guard let now = after[encounter.id] else { continue }
                result.append(now == was ? encounter : now)
            } else {
                result.append(encounter)
            }
        }
        let present = Set(result.map(\.id))
        for encounter in edited where before[encounter.id] == nil && !present.contains(encounter.id) {
            result.append(encounter)
        }
        return result
    }
}
