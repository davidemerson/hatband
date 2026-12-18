import SwiftUI

// Event mode's three faces: the banner on the Card tab, the sheet that
// starts it, and its row in Settings. The logic is `EventMode`; the state is
// `Settings.activeEvent`, written through `AppModel.startEvent`/`endEvent`.

extension View {
    /// The event banner above the content while event mode is on.
    @MainActor func eventBanner() -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            EventBanner()
        }
    }
}

/// "At <event>" and an End button, compact, on the Card tab while event
/// mode is on; nothing otherwise.
@MainActor struct EventBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let event = model.settings.activeEvent {
            HStack(spacing: 10) {
                Image(systemName: "calendar.badge.clock")
                    .foregroundStyle(Theme.tertiary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text("At \(event.label)")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    Text("New cards get this place and tag.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("Event mode is on: \(event.label)"))
                Spacer(minLength: 8)
                Button("End") {
                    EventActions.end(model)
                }
                .buttonStyle(.bordered)
                .tint(Theme.ink)
                .accessibilityLabel(Text("End Event Mode"))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Theme.secondary, in: RoundedRectangle(cornerRadius: Theme.radius))
            .padding(.horizontal)
            .padding(.top, 4)
        }
    }
}

/// Names the event, and the tag its people get.
@MainActor struct EventSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var label = ""
    @State private var tag = ""
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Event name", text: $label)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.next)
                    TextField(tagPrompt, text: $tag)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityLabel(Text("Tag"))
                } footer: {
                    Text("Until you end it, every card you save has this event as the place you met and the tag on the person. You can change either before saving. A blank tag is the event's name.")
                }
            }
            .grounded()
            .navigationTitle("Event Mode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start", role: .confirm) {
                        start()
                    }
                    .disabled(EventMode.event(label: label, tag: tag) == nil)
                }
            }
        }
        .onAppear {
            if !loaded, let event = model.settings.activeEvent {
                label = event.label
                tag = event.tag == event.label ? "" : event.tag
            }
            loaded = true
        }
    }

    private var tagPrompt: String {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? String(localized: "Tag") : String(localized: "Tag, \(name) if blank")
    }

    private func start() {
        do {
            try model.startEvent(label: label, tag: tag)
            if let event = model.settings.activeEvent {
                AccessibilityNotification.Announcement(String(localized: "Event mode on: \(event.label)")).post()
            }
            dismiss()
        } catch {
            model.error = AppError(error)
        }
    }
}

/// Event mode's row in Settings: start it, or see it and end it.
@MainActor struct EventModeSection: View {
    @Environment(AppModel.self) private var model
    @State private var starting = false

    var body: some View {
        Section {
            if let event = model.settings.activeEvent {
                LabeledContent("At", value: event.label)
                LabeledContent("Tag", value: event.tag)
            }
            // One button carries the sheet: on the Section it was repeated on
            // every row, and a sheet bound to one flag in several places
            // never came up.
            Button(model.settings.activeEvent == nil
                   ? LocalizedStringKey("Start Event Mode…") : LocalizedStringKey("Change Event…")) {
                starting = true
            }
            .sheet(isPresented: $starting) {
                EventSheet()
                    .privacyCovered()
            }
            if model.settings.activeEvent != nil {
                Button("End Event Mode") {
                    EventActions.end(model)
                }
            }
        } header: {
            Text("Event mode")
        } footer: {
            Text("At a conference or a meetup, name it once and every card you save there gets it as the place and a tag.")
        }
    }
}

/// Shared by the banner, People and Settings.
@MainActor enum EventActions {
    static func end(_ model: AppModel) {
        do {
            try model.endEvent()
            AccessibilityNotification.Announcement(String(localized: "Event mode ended")).post()
        } catch {
            model.error = AppError(error)
        }
    }
}
