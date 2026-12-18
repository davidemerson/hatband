import AppIntents
import SwiftUI
import WidgetKit

/// Control Center and Lock Screen: open the scanner.
@MainActor struct ScanControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "link.hatband.control.scan") {
            ControlWidgetButton(action: ScanCardIntent()) {
                Label("Scan a Card", systemImage: "qrcode.viewfinder")
            }
        }
        .displayName("Scan a Card")
        .description("Opens Hatband's scanner.")
    }
}

/// Control Center and Lock Screen: the selected card on the Lock Screen for
/// the length last chosen. The app builds it; the extension cannot sign.
@MainActor struct ShareControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "link.hatband.control.share") {
            ControlWidgetButton(action: ShareOnLockScreenIntent()) {
                Label("Share My Card", systemImage: "lock.iphone")
            }
        }
        .displayName("Share My Card")
        .description("Puts your card on the Lock Screen.")
    }
}
