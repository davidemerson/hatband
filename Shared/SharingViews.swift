import Foundation
import SwiftUI

// The presentations that mirror to Apple Watch, CarPlay and a paired Mac:
// never the QR, never the name.

/// The hat glyph alone: compact leading and minimal Dynamic Island.
nonisolated struct SharingGlyphView: View {
    var body: some View {
        Image(systemName: Theme.hat)
            .foregroundStyle(Theme.accent)
    }
}

/// The `.small` supplemental family (Apple Watch Smart Stack, CarPlay).
nonisolated struct SmallFamilyView: View {
    var body: some View {
        HStack(spacing: 8) {
            SharingGlyphView()
            Text("Your card is on your iPhone")
                .font(.caption)
                .foregroundStyle(Theme.ink)
        }
        .padding(8)
    }
}

/// The expanded Dynamic Island: glyph, "Sharing", the time left, and the
/// time it ends.
nonisolated struct SharingSummaryView: View {
    let endsAt: Date

    var body: some View {
        HStack(spacing: 8) {
            SharingGlyphView()
            VStack(alignment: .leading, spacing: 2) {
                Text("Sharing")
                    .font(.headline)
                Text("Ends at \(endsAt, style: .time)")
                    .font(.caption)
                    .foregroundStyle(Theme.tertiary)
            }
            Spacer(minLength: 0)
            CountdownText(endsAt: endsAt)
                .font(.title3.monospacedDigit())
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 96, alignment: .trailing)
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 8)
    }
}

/// The time left, counting down on its own: the system redraws it, so the
/// activity is never updated just to tick.
nonisolated struct CountdownText: View {
    let endsAt: Date

    var body: some View {
        Text(timerInterval: Countdown.range(now: Date(), endsAt: endsAt), countsDown: true)
            .accessibilityLabel(Text("Ends at \(endsAt, style: .time)"))
    }
}

nonisolated enum Countdown {
    /// From now to the end, or an empty range at the end once it has passed:
    /// a range whose lower bound is above its upper one traps.
    static func range(now: Date, endsAt: Date) -> ClosedRange<Date> {
        min(now, endsAt)...endsAt
    }
}
