import HatbandCore
import SwiftUI

/// The Lock Screen (`.medium`) presentation of the Live Activity, at most
/// 156 pt tall: a 136 pt white panel with the QR, the hat glyph in the
/// persona colour, the name when shown, "Scan to get my card" and the time
/// left. The other branches carry a line of text and no QR.
nonisolated struct LockScreenCardView: View {
    let presentation: Presentation
    let color: UInt8
    /// When the card leaves the Lock Screen; the card counts down to it.
    var endsAt: Date?

    static let panelSide: CGFloat = 136

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            switch presentation {
            case .card(let code, let name):
                panel(code)
                VStack(alignment: .leading, spacing: 6) {
                    glyph
                    if let name {
                        Text(name)
                            .font(.headline)
                            .foregroundStyle(Theme.ink)
                            .lineLimit(2)
                            .privacySensitive()
                    }
                    Text("Scan to get my card")
                        .font(.subheadline)
                        .foregroundStyle(Theme.tertiary)
                    if let endsAt {
                        CountdownText(endsAt: endsAt)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(Theme.tertiary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .dimmed:
                message("Tap to show card")
            case .expired:
                message("Card expired. Open Hatband.")
            case .unavailable:
                message("Open Hatband.")
            }
        }
        .padding(10)
        // One element with one sentence. Without this the whole panel was
        // silent: the QR is a `Shape` fill, the hat glyph is unlabelled, and
        // "Scan to get my card" was the only thing VoiceOver could reach — so
        // showing, dimmed, expired and unavailable were indistinguishable.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LockScreenCardView.spoken(presentation))
        .accessibilityValue(spokenEnd)
    }

    private var spokenEnd: Text {
        if case .card = presentation, let endsAt {
            return Text("Ends at \(endsAt, style: .time)")
        }
        return Text(verbatim: "")
    }

    /// What VoiceOver says for each presentation. A name is read out because
    /// the card is already on the Lock Screen for anyone to see; when the name
    /// is withheld the card is described without it.
    static func spoken(_ presentation: Presentation) -> String {
        switch presentation {
        case .card(_, let name?):
            String(localized: "\(name)'s Hatband card, as a QR code. Scan it to get the card.")
        case .card(_, nil):
            String(localized: "A Hatband card, as a QR code. Scan it to get the card.")
        case .dimmed:
            String(localized: "Hatband card hidden. Tap to show it.")
        case .expired:
            String(localized: "Hatband card expired. Open Hatband to share it again.")
        case .unavailable:
            String(localized: "Hatband card unavailable. Open Hatband.")
        }
    }

    private var glyph: some View {
        Image(systemName: Theme.hat)
            .font(.title3)
            .foregroundStyle(Theme.personaColor(color))
    }

    private func panel(_ code: QRCode) -> some View {
        RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
            .fill(Color.white)
            .frame(width: LockScreenCardView.panelSide, height: LockScreenCardView.panelSide)
            .overlay {
                BrandedQR(code: code)
                    .padding(6)
            }
    }

    private func message(_ text: LocalizedStringKey) -> some View {
        HStack(spacing: 10) {
            glyph
            Text(text)
                .font(.headline)
                .foregroundStyle(Theme.ink)
            Spacer(minLength: 0)
        }
    }
}
