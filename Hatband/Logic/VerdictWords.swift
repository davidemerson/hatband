import Foundation

/// The reasons `HatbandCore`'s validators give, said the way the app says
/// things. The core counts a length in bytes, which is the right unit for a
/// QR code and the wrong one for a person typing a name: "over 64 bytes"
/// becomes "too long" before anyone reads it.
nonisolated enum VerdictWords {
    static func reason(_ text: String) -> String {
        guard let range = text.range(of: #"over \d+ bytes$"#, options: .regularExpression) else { return text }
        let subject = text[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
        guard !subject.isEmpty else {
            return String(localized: "too long", comment: "A field's value is longer than a card can carry")
        }
        return String(localized: "\(subject) too long", comment: "Part of a field is longer than a card can carry")
    }
}
