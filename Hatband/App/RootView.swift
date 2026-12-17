import SwiftUI

/// Phase switch, the four tabs, the privacy cover, and the review, import,
/// changing-phones and error presentations.
@MainActor struct RootView: View {
    @Environment(AppModel.self) private var model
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
                    Button("Try again") {
                        Task { await model.load() }
                    }
                    .buttonStyle(.borderedProminent)
                    // A migration failure or a damaged file fails the same way
                    // every time, so "Try again" alone was a dead end whose only
                    // exit was deleting the app.
                    Button("Erase and start over", role: .destructive) {
                        discarding = true
                    }
                }
                .padding()
                .confirmationDialog("Erase and start over?", isPresented: $discarding, titleVisibility: .visible) {
                    Button("Erase everything", role: .destructive) {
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
                    SwiftUI.Tab("People", systemImage: "person.2", value: Tab.people) {
                        if model.locked {
                            LockedView()
                        } else {
                            PeopleView()
                        }
                    }
                    SwiftUI.Tab("Where", systemImage: "map", value: Tab.places) {
                        if model.locked {
                            LockedView()
                        } else {
                            WhereView()
                        }
                    }
                    // Settings decides for itself what it shows while locked:
                    // Erase has to be reachable when the key never will be.
                    SwiftUI.Tab("Settings", systemImage: "gearshape", value: Tab.settings) {
                        SettingsView()
                    }
                }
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
        .alert("Hatband", isPresented: errorPresented) {
            Button("OK") {}
        } message: {
            Text(model.error?.message ?? "")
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
