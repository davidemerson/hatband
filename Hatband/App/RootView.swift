import SwiftUI

/// Phase switch, the four tabs and the Scan accessory, the privacy cover, and
/// the review, import, changing-phones and error presentations.
@MainActor struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var discarding = false

    var body: some View {
        @Bindable var model = model
        ZStack {
            switch model.phase {
            case .loading:
                ProgressView()
            case .protectedDataUnavailable:
                Text("Unlock your iPhone to open Hatband.")
                    .padding()
            case .storeUnavailable:
                VStack(spacing: 16) {
                    Text("Hatband cannot open its storage.")
                        .font(.headline)
                    if let message = model.error?.message {
                        Text(message)
                            .font(.subheadline)
                            .foregroundStyle(Theme.tertiary)
                            .multilineTextAlignment(.center)
                    }
                    Button("Try Again") {
                        Task { await model.load() }
                    }
                    .buttonStyle(.glassProminent)
                    // A migration failure or a damaged file fails the same way
                    // every time, so "Try again" alone was a dead end whose only
                    // exit was deleting the app.
                    Button("Erase and Start Over", role: .destructive) {
                        discarding = true
                    }
                }
                .padding()
                .confirmationDialog("Erase and start over?", isPresented: $discarding, titleVisibility: .visible) {
                    Button("Erase Everything", role: .destructive) {
                        Task { await model.discardUnreadableStore() }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Every person you have scanned and where you met them will be deleted. Your own card and signing seed go too. This cannot be undone.")
                }
            case .onboarding:
                OnboardingView()
            case .recovery:
                RecoveryView()
            case .ready:
                TabView(selection: $model.route.tab) {
                    SwiftUI.Tab("Card", systemImage: Theme.hat, value: Tab.card) {
                        CardView()
                    }
                    // Each of these three decides for itself what it shows
                    // while locked: People and Where show `LockedView`, and
                    // Settings keeps Erase reachable when the key never will be.
                    SwiftUI.Tab("People", systemImage: "person.2", value: Tab.people) {
                        PeopleView()
                    }
                    SwiftUI.Tab("Where", systemImage: "map", value: Tab.places) {
                        WhereView()
                    }
                    SwiftUI.Tab("Settings", systemImage: "gearshape", value: Tab.settings) {
                        SettingsView()
                    }
                }
                // Scanning is the one thing done in a hurry, with someone
                // waiting: one tap from every tab.
                .tabViewBottomAccessory {
                    ScanAccessory()
                }
                // A launch during a Focus shows that Focus's persona.
                .task {
                    await model.applyCurrentFocus()
                }
                // A scanned card is kept: say so, with the way to it, and the
                // success haptic the scan itself already has.
                .overlay(alignment: .top) {
                    if let notice = model.saved {
                        SavedToast(notice: notice)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .animation(.snappy, value: model.saved)
                .sensoryFeedback(.success, trigger: model.saved?.id) { _, now in now != nil }
                .sheet(isPresented: $model.changingPhonesPrompt, onDismiss: {
                    model.dismissChangingPhonesPrompt()
                }) {
                    ChangingPhonesSheet()
                        .privacyCovered()
                }
            }
            if model.covered {
                PrivacyCover()
            }
        }
        .sheet(item: $model.pendingReview) { review in
            ReviewSheet(review: review)
                .privacyCovered()
        }
        .sheet(isPresented: importPresented) {
            ImportSheet()
                .privacyCovered()
        }
        .alert("Hatband", isPresented: errorPresented, presenting: model.error) { error in
            // Where the fix is a switch in Settings, the alert goes there.
            if error.action == .openSettings, let settings = URL(string: UIApplication.openSettingsURLString) {
                Button("Open Settings") {
                    openURL(settings)
                }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK") {}
            }
        } message: { error in
            Text(error.message)
        }
        .onChange(of: model.error) { _, error in
            // Declining Face ID is a choice the user just made, not news.
            if error == .cancelled {
                model.error = nil
            }
        }
    }

    private var importPresented: Binding<Bool> {
        Binding(
            get: { model.pendingImport != nil },
            set: { shown in
                if !shown {
                    model.pendingImport = nil
                }
            })
    }

    private var errorPresented: Binding<Bool> {
        Binding(
            get: { model.error != nil && model.error != .cancelled },
            set: { shown in
                if !shown {
                    model.error = nil
                }
            })
    }
}

/// "Saved Leopold Bloom" and a View button, over the top of the tabs for a
/// few seconds after a scanned card is kept.
@MainActor struct SavedToast: View {
    @Environment(AppModel.self) private var model
    let notice: SavedNotice

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Theme.ink)
                .accessibilityHidden(true)
            Text(SavedToast.text(notice))
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
            Spacer(minLength: 8)
            Button("View") {
                model.viewSaved()
            }
            .buttonStyle(.bordered)
            .tint(Theme.ink)
            .accessibilityLabel(Text("View \(notice.name ?? String(localized: "the person"))"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal)
        .padding(.top, 4)
        .onAppear {
            AccessibilityNotification.Announcement(SavedToast.text(notice)).post()
        }
    }

    /// "Saved Leopold Bloom", or "Saved" for a card with no name.
    nonisolated static func text(_ notice: SavedNotice) -> String {
        guard let name = notice.name else { return String(localized: "Saved") }
        return String(localized: "Saved \(name)", comment: "A scanned card was kept; the name is the person's")
    }
}

/// The Scan button above the tab bar. It reads "Scan a card" while the
/// accessory has room and "Scan" when the tab bar has shrunk around it.
@MainActor struct ScanAccessory: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        Button {
            model.route.scan()
        } label: {
            Group {
                if placement == .inline {
                    Label("Scan", systemImage: "qrcode.viewfinder")
                } else {
                    Label("Scan a Card", systemImage: "qrcode.viewfinder")
                }
            }
            .font(.headline)
            .frame(maxWidth: .infinity)
        }
        .accessibilityLabel("Scan a Card")
        .accessibilityHint("Opens the camera to read someone's card.")
    }
}
