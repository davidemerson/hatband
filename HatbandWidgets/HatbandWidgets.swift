import SwiftUI
import WidgetKit

/// The Home Screen widget, the Lock Screen scan launcher, the Live Activity
/// and the two controls.
@main
struct HatbandWidgetBundle: WidgetBundle {
    var body: some Widget {
        CardWidget()
        ScanLauncher()
        CardActivity()
        ScanControl()
        ShareControl()
    }
}
