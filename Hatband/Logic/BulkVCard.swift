import Foundation
import HatbandCore

/// Many people as one `.vcf`: each person's vCard exactly as Share as vCard
/// builds it, one after another, which is how Contacts and every other
/// reader take a file of several.
nonisolated enum BulkVCard {
    /// Empty for nobody. Each card ends in CRLF, so they simply follow one
    /// another.
    static func text(for people: [Person]) -> String {
        people.map { person in
            Links.vcard(for: person, met: person.encounters.first.map { Links.metNote(for: $0) }).text
        }.joined()
    }

    /// Everyone, or the people with `tag`, in the order given.
    static func people(_ people: [Person], tag: String?) -> [Person] {
        guard let tag else { return people }
        return people.filter { $0.tags.contains(tag) }
    }

    /// `Hatband people.vcf`, or the tag's name for a tagged export.
    /// A slash or colon in the tag becomes a hyphen, as in a card's file name.
    static func fileName(tag: String?) -> String {
        let base = String((tag ?? "").map { $0 == "/" || $0 == ":" ? "-" : $0 })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (base.isEmpty ? String(localized: "Hatband people") : base) + ".vcf"
    }
}
