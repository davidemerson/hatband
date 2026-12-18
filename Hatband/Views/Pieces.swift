import HatbandCore
import SwiftUI

/// Characters and QR version of a card, with how close it sits to the
/// form's limit said in words. Colour was the only thing separating a card
/// near its limit from one nowhere near it, which meant nothing to a reader
/// who cannot see it, and nothing at all in greyscale.
///
/// The byte count is the Inspector's alone, which is technical by design:
/// everywhere else a card's size is said in characters and the code's version.
@MainActor struct ByteMeter: View {
    let budget: Budget
    var form: CardForm = .fullQR
    var compact = false
    var showsBytes = false

    var body: some View {
        // One line while it fits; at the larger text sizes the parts stack
        // instead of truncating mid-number.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                parts
            }
            VStack(alignment: .leading, spacing: 2) {
                parts
            }
        }
        .font(Theme.mono)
        .foregroundStyle(ByteMeter.tone(budget, form: form))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ByteMeter.spoken(budget, form: form, bytes: showsBytes))
    }

    @ViewBuilder private var parts: some View {
        if showsBytes {
            Text(ByteMeter.bytesText(budget))
        }
        if !compact {
            Text(ByteMeter.charactersText(budget))
        }
        Text(ByteMeter.versionText(budget, form: form))
    }

    nonisolated static func limit(_ form: CardForm) -> Int {
        form == .lockScreen ? Budget.lockScreenMaxVersion : Budget.fullQRMaxVersion
    }

    /// The size in the locale's own words for bytes, never rounded to
    /// kilobytes: a QR code's capacity is counted byte by byte.
    nonisolated static func bytesText(_ budget: Budget) -> String {
        Int64(budget.bytes).formatted(.byteCount(style: .memory, allowedUnits: .bytes))
    }

    nonisolated static func charactersText(_ budget: Budget) -> String {
        String(localized: "\(budget.characters) characters", comment: "The length of a card's link")
    }

    /// The version, and whether it is close to the limit. "Near the limit" is
    /// the part the colour used to carry on its own.
    nonisolated static func versionText(_ budget: Budget, form: CardForm) -> String {
        guard let version = budget.version, version <= limit(form) else {
            return form == .lockScreen
                ? String(localized: "too big for the Lock Screen") : String(localized: "share as a file")
        }
        return near(version, form: form)
            ? String(localized: "QR v\(version), near the limit", comment: "QR code version")
            : String(localized: "QR v\(version)", comment: "QR code version")
    }

    /// Read aloud as a sentence rather than three numbers run together: the
    /// combined form said "412 B 88 chars QR v8".
    nonisolated static func spoken(_ budget: Budget, form: CardForm, bytes: Bool = false) -> String {
        let size = bytes
            ? String(localized: "\(bytesText(budget)), \(charactersText(budget))", comment: "A card's size: bytes, then characters")
            : charactersText(budget)
        guard let version = budget.version, version <= limit(form) else {
            return form == .lockScreen
                ? String(localized: "\(size). Too big for the Lock Screen.")
                : String(localized: "\(size). Too big for a QR code; share it as a file.")
        }
        return near(version, form: form)
            ? String(localized: "\(size). QR version \(version), near the limit.")
            : String(localized: "\(size). QR version \(version).")
    }

    /// Colour is reinforcement now, not the message.
    nonisolated static func tone(_ budget: Budget, form: CardForm) -> Color {
        guard let version = budget.version, version <= limit(form) else { return Theme.danger }
        return near(version, form: form) ? Theme.warning : Theme.tertiary
    }

    private nonisolated static func near(_ version: Int, form: CardForm) -> Bool {
        form == .lockScreen ? version > 8 : version > 20
    }
}

/// A row that pushes a screen when the push is driven by state, so it looks
/// like every `NavigationLink` row: the title, then the system's own forward
/// chevron at the trailing edge, never a hand-drawn one.
@MainActor struct DisclosureButton: View {
    private let title: LocalizedStringKey
    private let action: () -> Void

    init(_ title: LocalizedStringKey, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .foregroundStyle(Theme.ink)
                Spacer()
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(.isButton)
    }
}

/// A list row with the `+` marker.
@MainActor struct PlusRow<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("+")
                .font(Theme.mono)
                .foregroundStyle(Theme.tertiary)
                .accessibilityHidden(true)
            content
        }
    }
}

/// Keys, ids and metadata in SF Mono. Not selectable: a copy goes
/// through `Pasteboard` (local, expiring), which the system Copy menu
/// would bypass.
@MainActor struct MonoText: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(Theme.mono)
    }
}

/// A passphrase entry that can be shown in the clear: generated
/// passphrases are read off paper, so the words must be checkable.
@MainActor struct PassphraseField: View {
    let title: LocalizedStringKey
    @Binding var text: String
    @State private var revealed = false

    init(_ title: LocalizedStringKey, text: Binding<String>) {
        self.title = title
        _text = text
    }

    var body: some View {
        HStack {
            Group {
                if revealed {
                    TextField(title, text: $text)
                } else {
                    SecureField(title, text: $text)
                }
            }
            .font(Theme.mono)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            Button {
                revealed.toggle()
            } label: {
                Image(systemName: revealed ? "eye.slash" : "eye")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(PassphraseField.toggleLabel(revealed: revealed))
        }
    }

    /// The reveal button's VoiceOver label.
    nonisolated static func toggleLabel(revealed: Bool) -> String {
        revealed ? String(localized: "Hide passphrase") : String(localized: "Show passphrase")
    }
}

/// Over everything while the scene is inactive or the screen is captured.
@MainActor struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Theme.ground
            Image(systemName: Theme.hat)
                .font(.system(size: 48))
                .foregroundStyle(Theme.tertiary)
        }
        .ignoresSafeArea()
    }
}

/// `PrivacyCover` over a presented sheet. A sheet is presented above
/// `RootView`, so the cover there never reaches it; every sheet root
/// wears this instead.
@MainActor struct PrivacyCovered: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        ZStack {
            content
            if model.covered {
                PrivacyCover()
            }
        }
    }
}

/// Copy, and say so. Every copy in the app went through `Pasteboard` and
/// then said nothing, so the only way to know it worked was to paste
/// somewhere else. The clipboard clears itself after a minute; that is said
/// once in a footer near the button rather than on the button, which would
/// be a sentence you read a hundred times.
@MainActor struct CopyButton<Content: View>: View {
    let text: String
    /// The label a reader hears, and sees when the button carries a title.
    let label: String
    /// What a reader hears for a moment after the copy.
    let copiedLabel: String
    private let content: (_ copied: Bool) -> Content
    @State private var copied = false

    /// A button whose face is `content`, told whether a copy just happened.
    init(text: String, label: String, copiedLabel: String = String(localized: "Copied"),
         @ViewBuilder content: @escaping (_ copied: Bool) -> Content) {
        self.text = text
        self.label = label
        self.copiedLabel = copiedLabel
        self.content = content
    }

    var body: some View {
        Button {
            Pasteboard.copy(text)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.6))
                copied = false
            }
        } label: {
            content(copied)
        }
        .buttonStyle(.borderless)
        .sensoryFeedback(.success, trigger: copied) { _, now in now }
        .accessibilityLabel(copied ? copiedLabel : label)
    }
}

extension CopyButton where Content == CopyButtonFace {
    /// `title` nil gives the icon-only form used beside a row.
    init(text: String, label: String, title: String? = nil) {
        self.init(text: text, label: label) { copied in
            CopyButtonFace(title: title, copied: copied)
        }
    }
}

/// The standard face: a title that reads "Copied" for a moment, or an icon
/// that turns into a tick.
@MainActor struct CopyButtonFace: View {
    let title: String?
    let copied: Bool

    var body: some View {
        if let title {
            copied ? Text("Copied") : Text(title)
        } else {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
        }
    }
}

/// Tags as rows, each with a remove button, then a field that adds one and,
/// when given, the tags already in use as one-tap suggestions. The typed
/// text belongs to the caller, so a Save can take a tag that was typed but
/// never submitted.
@MainActor struct TagEditor: View {
    @Binding var tags: [String]
    @Binding var text: String
    var suggestions: [String] = []
    /// Called after every change to `tags`.
    var onChange: () -> Void = {}

    var body: some View {
        ForEach(tags, id: \.self) { tag in
            HStack {
                Text(tag)
                Spacer()
                Button {
                    tags.removeAll { $0 == tag }
                    onChange()
                } label: {
                    Image(systemName: "xmark.circle")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Remove \(tag)", comment: "Removes a tag"))
            }
        }
        TextField("Add a tag", text: $text)
            .onSubmit {
                let next = TagEditor.adding(text, to: tags)
                text = ""
                if next != tags {
                    tags = next
                    onChange()
                }
            }
        let offered = suggestions.filter { !tags.contains($0) }
        if !offered.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(offered, id: \.self) { name in
                        Button {
                            tags.append(name)
                            onChange()
                        } label: {
                            Label(name, systemImage: "plus")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel(Text("Add the tag \(name)"))
                    }
                }
            }
        }
    }

    /// `tags` with the typed text trimmed and appended, unless it is empty
    /// or already there.
    nonisolated static func adding(_ text: String, to tags: [String]) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !tags.contains(trimmed) else { return tags }
        return tags + [trimmed]
    }
}

nonisolated extension Card {
    /// The name, or "Unnamed": the one word for a card without one, wherever
    /// a name would go.
    var displayName: String {
        name ?? String(localized: "Unnamed", comment: "A card with no name on it")
    }
}

/// The two ways the app writes a day, one per context: how long ago, for
/// when you last met someone, and the abbreviated date everywhere else. The
/// locale decides the words and the order.
nonisolated enum DayText {
    /// "yesterday", "3 weeks ago", for the middle of a sentence.
    static func relative(_ date: Date, now: Date = Date()) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .full
        formatter.formattingContext = .middleOfSentence
        return formatter.localizedString(for: date, relativeTo: now)
    }

    /// "17 Dec 2026", "Dec 17, 2026".
    static func abbreviated(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .omitted)
    }

    /// A card's `issuedDay`, a civil day with no time zone, as an
    /// abbreviated date. Formatted in UTC so no zone moves it a day.
    static func issued(_ issuedDay: UInt32) -> String {
        let day = Day.civil(Int(issuedDay))
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        guard let date = utc.date(from: DateComponents(year: day.year, month: day.month, day: day.day)) else {
            return "\(day.year)-\(day.month)-\(day.day)"
        }
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.timeZone = utc.timeZone
        return date.formatted(style)
    }
}

extension View {
    /// The privacy cover over this view while `AppModel.covered`.
    @MainActor func privacyCovered() -> some View {
        modifier(PrivacyCovered())
    }

    /// The nnix ground behind a `List` or `Form`, in place of the system
    /// grouped background. Rows keep their own surface.
    @MainActor func grounded() -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.ground)
    }
}

/// A fingerprint as uppercase hex in groups of four, eight to a line.
@MainActor struct FingerprintText: View {
    let bytes: [UInt8]

    var body: some View {
        Text(FingerprintText.display(bytes))
            .font(Theme.mono)
    }

    nonisolated static func display(_ bytes: [UInt8]) -> String {
        let digits = Array(Hex.string(bytes).uppercased())
        var groups: [String] = []
        var index = 0
        while index < digits.count {
            let end = min(index + 4, digits.count)
            groups.append(String(digits[index..<end]))
            index = end
        }
        var lines: [String] = []
        var start = 0
        while start < groups.count {
            let end = min(start + 8, groups.count)
            lines.append(groups[start..<end].joined(separator: " "))
            start = end
        }
        return lines.joined(separator: "\n")
    }
}
