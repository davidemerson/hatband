import SwiftUI

/// Everyone, or everyone with one tag, as one `.vcf` for Contacts or
/// another app. The file is plain text, so the sheet says so before the
/// button that makes it.
@MainActor struct BulkExportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Nil for everyone.
    @State private var tag: String?

    /// Opens on the tag the People list is filtered by, if any.
    init(tag: String?) {
        _tag = State(initialValue: tag)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("People", selection: $tag) {
                        Text("Everyone").tag(nil as String?)
                        ForEach(model.tagNames, id: \.self) { name in
                            Text("Tagged \(name)").tag(name as String?)
                        }
                    }
                    LabeledContent("In the file") {
                        Text("\(chosen.count) people", comment: "Plural: how many people go in the vCard file")
                    }
                } footer: {
                    Text("Each card carries what the person put on it, the day you met and your note. Never where you were.")
                }
                Section {
                    Label {
                        Text(BulkExportSheet.warning)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(Theme.warning)
                    }
                    .accessibilityElement(children: .combine)
                } header: {
                    Text("Before you export")
                }
                Section {
                    ShareLink(item: file, preview: SharePreview(file.name)) {
                        Label {
                            Text("Export \(chosen.count) people as an unencrypted vCard", comment: "Plural: how many people go in the vCard file")
                        } icon: {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                    .disabled(chosen.isEmpty)
                }
            }
            .grounded()
            .navigationTitle("Export as vCard")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) {
                        dismiss()
                    }
                }
            }
        }
    }

    nonisolated static let warning = String(localized: "This file is not encrypted. Anyone who gets a copy can read every name, number, address and note in it. Once it leaves Hatband, Hatband cannot protect it or take it back.")

    private var chosen: [Person] {
        BulkVCard.people(model.people(matching: ""), tag: tag)
    }

    private var file: VCardFile {
        VCardFile(bytes: Array(BulkVCard.text(for: chosen).utf8), name: BulkVCard.fileName(tag: tag))
    }
}
