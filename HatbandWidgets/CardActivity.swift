import ActivityKit
import Foundation
import SwiftUI
import WidgetKit

/// The Live Activity. Only the Lock Screen presentation carries the QR and
/// the name; compact, minimal, expanded and `.small` mirror to Watch,
/// CarPlay and a paired Mac, so they show a glyph, "Sharing" and the time
/// left at most.
@MainActor struct CardActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: HatbandAttributes.self) { context in
            CardActivityContent(context: context)
                .widgetURL(CardActivity.showURL(personaID: context.attributes.personaID))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    SharingSummaryView(endsAt: context.state.endsAt)
                }
            } compactLeading: {
                SharingGlyphView()
            } compactTrailing: {
                CompactCountdown(endsAt: context.state.endsAt)
            } minimal: {
                SharingGlyphView()
            }
            .widgetURL(CardActivity.showURL(personaID: context.attributes.personaID))
        }
        .supplementalActivityFamilies([.small])
    }

    /// `hatband://show?persona=<hex>`, handled by `AppModel.handle(url:)`.
    nonisolated static func showURL(personaID: String) -> URL {
        DeepLink.show(persona: personaID).url
    }
}

/// Switches on the activity family: `.small` never shows the card.
@MainActor struct CardActivityContent: View {
    let context: ActivityViewContext<HatbandAttributes>
    @Environment(\.activityFamily) private var activityFamily
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @Environment(\.isActivityFullscreen) private var isActivityFullscreen

    var body: some View {
        Group {
            switch activityFamily {
            case .small:
                SmallFamilyView()
            default:
                LockScreenCardView(presentation: presentation, color: context.attributes.color,
                                   endsAt: context.state.endsAt)
            }
        }
        // StandBy shows the activity full screen on a black stand; the ground
        // there would be a grey slab around the card at night.
        .activityBackgroundTint(isActivityFullscreen ? Color.black : Theme.ground)
    }

    private var presentation: Presentation {
        LiveActivityPresentation.decide(
            state: context.state,
            isStale: context.isStale,
            isLuminanceReduced: isLuminanceReduced,
            now: Date())
    }
}

/// The compact trailing Dynamic Island: the time left. On iOS 27, when the
/// island is narrowed (landscape), only a timer glyph fits beside the hat.
@MainActor struct CompactCountdown: View {
    let endsAt: Date

    var body: some View {
        if #available(iOS 27.0, *) {
            WidthAwareCountdown(endsAt: endsAt)
        } else {
            FullCountdown(endsAt: endsAt)
        }
    }
}

@available(iOS 27.0, *)
@MainActor private struct WidthAwareCountdown: View {
    let endsAt: Date
    @Environment(\.isDynamicIslandLimitedInWidth) private var isLimited

    var body: some View {
        if isLimited {
            Image(systemName: "timer")
                .foregroundStyle(Theme.accent)
                .accessibilityLabel(Text("Ends at \(endsAt, style: .time)"))
        } else {
            FullCountdown(endsAt: endsAt)
        }
    }
}

@MainActor private struct FullCountdown: View {
    let endsAt: Date

    var body: some View {
        CountdownText(endsAt: endsAt)
            .font(.caption.monospacedDigit())
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: 56)
    }
}
