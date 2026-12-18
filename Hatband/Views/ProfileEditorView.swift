import Foundation
import HatbandCore
import PhotosUI
import SwiftUI
import UIKit

/// The canonical profile, or an alias persona's own. Every field commits
/// through `Normalize` and `FieldValidator`: nothing is stored until it
/// normalises, and warnings stay on screen. The canonical editor is
/// presented as a sheet and brings its own `NavigationStack`; the alias
/// editor is pushed from `PersonaEditorView` and has none.
@MainActor struct ProfileEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Nil for the canonical profile, saved through the model; otherwise
    /// the alias profile, handed back through `onDone`.
    private let alias: Profile?
    private let onDone: ((Profile) -> Void)?
    @State private var draft = ProfileDraft()
    /// The draft as loaded, to tell an edit from none.
    @State private var loadedDraft = ProfileDraft()
    @State private var loaded = false
    @State private var confirmingDiscard = false
    /// Advances on every Done refused for a problem: the error haptic, and
    /// the scroll to the first problem, which may be a screen away.
    @State private var refusals = 0
    /// Row id to label as loaded, so a rename can be told from a delete.
    @State private var originalCustomLabels: [UUID: String] = [:]
    @State private var problems: [String: String] = [:]
    @State private var warnings: [String: String] = [:]
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var saving = false
    /// The link that was found, per field. Keyed on the link rather than the
    /// field, so editing the handle changes the link and the tick goes with
    /// it: a checkmark can never outlive the value it was about.
    @State private var verified: [String: String] = [:]
    @State private var checking: String?
    @ScaledMetric(relativeTo: .body) private var photoSide: CGFloat = 56

    init() {
        alias = nil
        onDone = nil
    }

    init(alias: Profile, onDone: @escaping (Profile) -> Void) {
        self.alias = alias
        self.onDone = onDone
    }

    var body: some View {
        if alias == nil {
            NavigationStack {
                editor
            }
        } else {
            editor
        }
    }

    private var editor: some View {
        ScrollViewReader { proxy in
            Form {
                identitySection
                channelsSection
                keysSection
                customSection
            }
            .onChange(of: refusals) { _, _ in
                if let first = ProfileEditorView.firstProblem(in: problems, custom: draft.custom) {
                    withAnimation {
                        proxy.scrollTo(first, anchor: .center)
                    }
                }
            }
        }
        .sensoryFeedback(.error, trigger: refusals)
        .grounded()
        .navigationTitle(alias == nil ? LocalizedStringKey("Profile") : LocalizedStringKey("Alias"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", role: .cancel) {
                    if hasEdits {
                        confirmingDiscard = true
                    } else {
                        dismiss()
                    }
                }
                .confirmationDialog("Discard your changes?", isPresented: $confirmingDiscard,
                                    titleVisibility: .visible) {
                    Button("Discard Changes", role: .destructive) {
                        dismiss()
                    }
                    Button("Keep Editing", role: .cancel) {}
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", role: .confirm) {
                    done()
                }
                .disabled(saving)
            }
        }
        // Cancel asks before an edited draft goes; a swipe down, or the Back
        // chevron of the pushed alias editor, would not have asked.
        .interactiveDismissDisabled(hasEdits)
        .navigationBarBackButtonHidden(alias != nil && hasEdits)
        .onAppear {
            if !loaded {
                draft = ProfileDraft(profile: alias ?? model.profile)
                loadedDraft = draft
                originalCustomLabels = Dictionary(uniqueKeysWithValues: draft.custom.map { ($0.id, $0.label) })
                loaded = true
            }
        }
        .onChange(of: pickedPhoto) { _, item in
            load(item)
        }
    }

    // MARK: - Sections

    private var identitySection: some View {
        Section {
            field("Name", text: $draft.name, key: "name", content: .name)
            field("Pronouns, e.g. she/her", text: $draft.pronouns, key: "pronouns")
            field("Title or role", text: $draft.title, key: "title", content: .jobTitle)
            field("Company", text: $draft.company, key: "company", content: .organizationName)
            photoRow
        } header: {
            Text("Name")
        } footer: {
            Text("Pronouns travel with your name on every card but the Lock Screen one. A title goes wherever the company does.")
        }
    }

    private var channelsSection: some View {
        // Labelled rows rather than placeholders: a placeholder goes the
        // moment the field has text, and with it what the field was for.
        Section("Channels") {
            field("Phone", prompt: "+ country code and number", text: $draft.phone, key: "phone",
                  content: .telephoneNumber, keyboard: .phonePad)
            field("Email", prompt: "name@example.com", text: $draft.email, key: "email", content: .emailAddress,
                  keyboard: .emailAddress, lowercase: true)
            field("Website", prompt: "example.com", text: $draft.website, key: "website", content: .URL,
                  keyboard: .URL, lowercase: true)
            field("GitHub", prompt: "User or URL", text: $draft.github, key: "github", lowercase: true)
            field("LinkedIn", prompt: "Slug or URL", text: $draft.linkedin, key: "linkedin", lowercase: true)
            field("Mastodon", prompt: "@user@instance", text: $draft.mastodon, key: "mastodon", lowercase: true)
            field("Signal", prompt: "signal.me/#…", text: $draft.signal, key: "signal", keyboard: .URL,
                  lowercase: true)
            if let warning = signalWarning {
                Text(warning)
                    .font(.footnote)
                    .foregroundStyle(Theme.warning)
            }
            field("Calendly", prompt: "Path or URL", text: $draft.calendly, key: "calendly", lowercase: true)
        }
    }

    private var keysSection: some View {
        Section {
            TextField("SSH public key line", text: $draft.ssh, axis: .vertical)
                .id("ssh")
                .font(Theme.mono)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            note(for: "ssh")
            if let stored = draft.storedSSH, draft.ssh.isEmpty {
                HStack {
                    Text("RSA key, stored as \(SSHPublicKey.fingerprintString(sha256: stored.bytes))")
                        .font(.footnote)
                    Spacer()
                    Button("Remove", role: .destructive) {
                        draft.storedSSH = nil
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove the stored RSA key")
                }
            }
            TextField("GPG fingerprint", text: $draft.gpgFingerprint)
                .id("gpgFingerprint")
                .font(Theme.mono)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            note(for: "gpgFingerprint")
            TextField("GPG public key, armored", text: $draft.gpgKey, axis: .vertical)
                .id("gpgKey")
                .font(Theme.mono)
                .lineLimit(2...6)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            note(for: "gpgKey")
            if let key = draft.storedGPGKey, draft.gpgKey.isEmpty {
                HStack {
                    Text("Key on file, \(Int64(key.count).formatted(.byteCount(style: .file)))")
                        .font(.footnote)
                    Spacer()
                    Button("Remove", role: .destructive) {
                        draft.storedGPGKey = nil
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove the stored GPG key")
                }
            }
        } header: {
            Text("Keys")
        } footer: {
            Text("Ed25519 and ECDSA keys go in the code; RSA travels as a fingerprint. A GPG key is kept only when it hashes to the fingerprint, and rides in file and link shares.")
        }
    }

    private var customSection: some View {
        Section {
            ForEach($draft.custom) { $item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        TextField("Label", text: $item.label)
                        Picker("Kind", selection: $item.kind) {
                            ForEach(CustomKind.allCases, id: \.self) { kind in
                                Text(ProfileEditorView.kindName(kind)).tag(kind)
                            }
                        }
                        .labelsHidden()
                    }
                    TextField("Value", text: $item.value, axis: .vertical)
                        .textInputAutocapitalization(item.kind == .text ? nil : TextInputAutocapitalization.never)
                        .autocorrectionDisabled(item.kind != .text)
                    note(for: "custom-\(item.id.uuidString)")
                }
                .id("custom-\(item.id.uuidString)")
            }
            .onDelete { offsets in
                draft.custom.remove(atOffsets: offsets)
            }
            Button {
                draft.custom.append(ProfileDraft.CustomDraft(id: UUID(), label: "", value: "", kind: .text))
            } label: {
                Label("Add Field", systemImage: "plus")
            }
            .id("custom")
            note(for: "custom")
        } header: {
            Text("Custom fields")
        } footer: {
            Text("Up to \(Limits.file.customFields) fields, with labels of up to 24 letters. A QR code carries values of up to 128 letters, and files and links up to 1,024. Letters outside the Latin alphabet count for more.")
        }
    }

    private var hasEdits: Bool {
        loaded && draft != loadedDraft
    }

    // MARK: - Pieces

    /// A field. With a `prompt`, a channel: the title stays beside the field
    /// as its label, and the prompt is the placeholder.
    @ViewBuilder private func field(_ title: LocalizedStringKey, prompt: LocalizedStringKey? = nil,
                                    text: Binding<String>, key: String,
                                    content: UITextContentType? = nil, keyboard: UIKeyboardType = .default,
                                    lowercase: Bool = false) -> some View {
        Group {
            if let prompt {
                LabeledContent {
                    TextField(title, text: text, prompt: Text(prompt))
                        .multilineTextAlignment(.trailing)
                } label: {
                    Text(title)
                }
            } else {
                TextField(title, text: text)
            }
        }
            .id(key)
            .textContentType(content)
            .keyboardType(keyboard)
            .textInputAutocapitalization(lowercase ? TextInputAutocapitalization.never : nil)
            .autocorrectionDisabled(lowercase)
        note(for: key)
        if problems[key] == nil, let preview = ProfileDraft.preview(key: key, text: text.wrappedValue) {
            previewRow(key: key, preview: preview, text: text.wrappedValue)
        }
    }

    /// The link the field becomes: tap to copy it, and where the service can
    /// be asked, a button that names the host before it is contacted.
    @ViewBuilder private func previewRow(key: String, preview: String, text: String) -> some View {
        HStack(spacing: 6) {
            CopyButton(text: preview,
                       label: ProfileEditorView.previewLabel(preview, verified: verified[key] == preview, copied: false),
                       copiedLabel: ProfileEditorView.previewLabel(preview, verified: false, copied: true)) { copied in
                HStack(spacing: 4) {
                    (copied ? Text("Copied") : Text(preview))
                        .font(.footnote)
                        .foregroundStyle(Theme.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if verified[key] == preview {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(Theme.tertiary)
                    }
                }
            }
            Spacer(minLength: 8)
            if let target = ProfileDraft.checkTarget(key: key, text: text), verified[key] != preview {
                if checking == key {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Check \(target.host)") { check(key, target) }
                        .font(.footnote)
                        .buttonStyle(.borderless)
                }
            }
        }
    }

    /// What a reader hears on the preview: the link, whether the host has
    /// confirmed it, and the copy that just happened.
    nonisolated static func previewLabel(_ preview: String, verified: Bool, copied: Bool) -> String {
        if copied { return String(localized: "\(preview). Copied.") }
        return verified
            ? String(localized: "\(preview), the host knows it. Copy link.") : String(localized: "\(preview). Copy link.")
    }

    /// One request, from this tap, to the host the button named.
    private func check(_ key: String, _ target: FetchTarget) {
        checking = key
        Task {
            do {
                _ = try await ExplicitFetch.get(target, maxBytes: 65_536)
                if let found = ProfileDraft.preview(key: key, text: draft.value(for: key)) {
                    verified[key] = found
                }
                warnings[key] = nil
            } catch {
                warnings[key] = String(localized: "No answer from \(target.host). It may not know that one, or you may be offline.")
            }
            checking = nil
        }
    }

    @ViewBuilder private func note(for key: String) -> some View {
        if let problem = problems[key] {
            Text(problem)
                .font(.footnote)
                .foregroundStyle(Theme.danger)
        } else if let warning = warnings[key] {
            Text(warning)
                .font(.footnote)
                .foregroundStyle(Theme.warning)
        }
    }

    @ViewBuilder private var photoRow: some View {
        HStack(spacing: 12) {
            if let photo = draft.photo, let image = UIImage(data: Data(photo)) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: photoSide, height: photoSide)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
                    .accessibilityHidden(true)
            }
            let photoTitle = draft.photo == nil ? String(localized: "Choose Photo") : String(localized: "Change Photo")
            PhotosPicker(selection: $pickedPhoto, matching: .images) {
                Label(photoTitle, systemImage: "person.crop.square")
            }
            .id("photo")
            .buttonStyle(.borderless)
            if draft.photo != nil {
                Spacer()
                Button("Remove", role: .destructive) {
                    draft.photo = nil
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove the photo")
            }
        }
        note(for: "photo")
        Text("Never in a QR code; carried by file and link shares, at most 256 pixels and 12 KB, stripped of camera data.")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    /// Shown whenever the link is the phone form, whether or not the
    /// phone field is filled in.
    private var signalWarning: String? {
        guard let link = try? SignalLink.parse(draft.signal), link.disclosesPhoneNumber else { return nil }
        return String(localized: "This Signal link contains your phone number. Anyone who scans the card gets it, even when the phone field is left out.")
    }

    /// The problem keys in the order the form shows them.
    nonisolated static let fieldOrder = ["name", "pronouns", "title", "company", "photo", "phone", "email",
                                         "website", "github", "linkedin", "mastodon", "signal", "calendly", "ssh",
                                         "gpgFingerprint", "gpgKey"]

    /// The first field, top to bottom, with a problem: where Done scrolls.
    nonisolated static func firstProblem(in problems: [String: String], custom: [ProfileDraft.CustomDraft]) -> String? {
        let order = fieldOrder + custom.map { "custom-\($0.id.uuidString)" } + ["custom"]
        return order.first { problems[$0] != nil } ?? problems.keys.sorted().first
    }

    static func kindName(_ kind: CustomKind) -> String {
        switch kind {
        case .text: return String(localized: "Text")
        case .url: return String(localized: "Link")
        case .email: return String(localized: "Email")
        case .phone: return String(localized: "Phone")
        case .key: return String(localized: "Key")
        }
    }

    // MARK: - Actions

    private func load(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    problems["photo"] = String(localized: "That photo could not be read.")
                    pickedPhoto = nil
                    return
                }
                guard let jpeg = Photo.thumbnailJPEG(from: data),
                      FieldValidator.photo(byteCount: jpeg.count, limits: .file).isAccepted
                else {
                    problems["photo"] = String(localized: "That photo could not be made small enough.")
                    pickedPhoto = nil
                    return
                }
                draft.photo = jpeg
                problems["photo"] = nil
            } catch {
                problems["photo"] = String(localized: "That photo could not be read.")
            }
            pickedPhoto = nil
        }
    }

    private func done() {
        let result = draft.commit()
        problems = result.problems
        warnings = result.warnings
        guard let profile = result.profile else {
            refusals += 1
            return
        }
        if let onDone {
            onDone(profile)
            dismiss()
            return
        }
        saving = true
        Task {
            do {
                try await model.saveProfile(
                    profile,
                    renamedCustomLabels: ProfileDraft.renamedLabels(from: originalCustomLabels, to: draft.custom))
                dismiss()
            } catch {
                model.error = AppError(error)
            }
            saving = false
        }
    }
}
