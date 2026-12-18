import HatbandCore
import SwiftUI

/// The Card tab: the full-QR code of the selected persona in a white
/// panel, its meter, and the doors to scanning, sharing, printing, the
/// Lock Screen and the inspector.
@MainActor struct CardView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    /// Between `onAppear` and `onDisappear`: the tab on screen, so a scene
    /// change should touch the brightness.
    @State private var visible = false
    /// The signed card, its code and the file share, rebuilt only when
    /// `renderKey` changes: Ed25519 signatures are randomised, so signing
    /// on every body evaluation would redraw a different code each time.
    @State private var shown: Rendered?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    personaMenu
                    panel
                    details
                }
                .padding()
            }
            .background(Theme.ground)
            .eventBanner()
            .navigationTitle("Card")
            // Scan is the accessory above the tab bar (`RootView`), so the
            // toolbar keeps the two things done often and folds the rest.
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    shareMenu
                    Button {
                        model.route.sheet = .sharing
                    } label: {
                        // Filled while a card is live, so "am I still sharing?"
                        // is answered without reopening the sheet that started it.
                        Label(model.sharing == nil ? LocalizedStringKey("Lock Screen") : LocalizedStringKey("Lock Screen, sharing"),
                              systemImage: model.sharing == nil ? "lock.iphone" : "lock.iphone.open")
                    }
                    Menu {
                        Button {
                            model.route.sheet = .print
                        } label: {
                            Label("Print", systemImage: "printer")
                        }
                        Button {
                            model.route.sheet = .inspector
                        } label: {
                            Label("Inspector", systemImage: "info.circle")
                        }
                    } label: {
                        Label("More", systemImage: "ellipsis")
                    }
                }
            }
        }
        .onAppear {
            visible = true
        }
        .onDisappear {
            visible = false
            Screen.restoreBrightness()
        }
        .onChange(of: fullBrightness, initial: true) { _, bright in
            if bright {
                Screen.raiseBrightness()
            } else {
                Screen.restoreBrightness()
            }
        }
        .onChange(of: renderKey, initial: true) { _, _ in
            shown = rendered()
        }
        .sheet(item: cardSheet) { which in
            presented(which)
                .privacyCovered()
        }
    }

    // MARK: - Pieces

    private var selected: Persona? {
        model.selectedPersona
    }

    private var personaMenu: some View {
        Menu {
            personaChoices
            Divider()
            Button("Personas…") {
                model.route.sheet = .personas
            }
            Button("Profile…") {
                model.route.sheet = .profile
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: selected?.isAlias == true ? Theme.flower : Theme.hat)
                    .foregroundStyle(Theme.personaColor(selected?.color ?? 0))
                    .accessibilityHidden(true)
                Text(selected?.label ?? "Persona")
                    .font(.headline)
                // The system's menu indicator, as on every pop-up button.
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Theme.ink)
            // "Persona: Work", not "Work" and a glyph.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Persona: \(selected?.label ?? String(localized: "None"))"))
            .accessibilityHint(Text("Chooses which card to show."))
        }
    }

    /// The personas, from the menu above the card and from a long press on
    /// the card itself; the one on show is ticked.
    @ViewBuilder private var personaChoices: some View {
        ForEach(model.personas, id: \.id) { persona in
            Button {
                model.select(persona)
            } label: {
                if persona.id == model.selectedPersonaID {
                    Label(persona.label, systemImage: "checkmark")
                } else {
                    Label(persona.label, systemImage: persona.isAlias ? Theme.flower : Theme.hat)
                }
            }
        }
    }

    /// The white panel: the code, a cover while the screen is captured,
    /// or the reason there is no code.
    private var panel: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Theme.radius)
                .fill(.white)
            if model.captured {
                VStack(spacing: 8) {
                    Image(systemName: "eye.slash")
                        .font(.title)
                        .accessibilityHidden(true)
                    Text("Hidden while the screen is recorded or mirrored.")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(.black)
                .padding()
            } else if let code = shown?.code {
                BrandedQR(code: code)
                    .aspectRatio(1, contentMode: .fit)
                    .padding(12)
                    .accessibilityLabel("Your card as a QR code")
            } else if let shown {
                Text(shown.problem ?? String(localized: "This card is too big for a QR code. Share it as a file."))
                    .font(.footnote)
                    .foregroundStyle(.black)
                    .multilineTextAlignment(.center)
                    .padding()
            } else {
                ProgressView()
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 360)
        .contextMenu {
            if model.personas.count > 1 {
                personaChoices
            }
        }
    }

    private var details: some View {
        VStack(spacing: 4) {
            if let name = shown?.card?.name {
                Text(name)
                    .font(.title3.bold())
            }
            if let company = shown?.card?.company {
                Text(company)
                    .foregroundStyle(.secondary)
            }
            if let budget = shown?.budget {
                ByteMeter(budget: budget, form: .fullQR)
            }
            if let sharing = model.sharing {
                Text("On the Lock Screen until \(sharing.endsAt, style: .time)")
                    .font(.footnote)
                    .foregroundStyle(Theme.tertiary)
            }
        }
    }

    /// The link form and the `.hatband` file, both from the file card signed
    /// in `rendered()`. The preview is given rather than left to the system:
    /// without one the share sheet fetches the page for metadata, and this
    /// app asks nothing of the network it has not been told to.
    /// Disabled while there is nothing to offer: without a file card the
    /// menu used to open empty.
    private var shareMenu: some View {
        Menu {
            if let url = shown?.fileURL {
                ShareLink(item: url, preview: SharePreview(shown?.card?.name ?? String(localized: "Hatband card"))) {
                    Label("Share as Link", systemImage: "link")
                }
            }
            if let persona = selected, let bytes = shown?.fileBytes {
                ShareLink(item: CardFile(bytes: bytes, name: CardView.fileBase(shown?.card?.name ?? persona.label) + ".hatband"),
                          preview: SharePreview(String(localized: "Hatband card"))) {
                    Label("Share as File", systemImage: "doc")
                }
            }
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        .disabled(!CardView.canShare(shown, persona: selected))
    }

    /// Whether the share menu has anything in it.
    nonisolated static func canShare(_ shown: Rendered?, persona: Persona?) -> Bool {
        shown?.fileURL != nil || (persona != nil && shown?.fileBytes != nil)
    }

    @ViewBuilder private func presented(_ sheet: Sheet) -> some View {
        switch sheet {
        case .scan:
            ScanView()
        // Three short sheets: half height first, the card still in view
        // above them, and pulled up when there is more to read.
        case .sharing:
            SharingSheet()
                .presentationDetents([.medium, .large])
        case .inspector:
            InspectorView()
                .presentationDetents([.medium, .large])
        case .print:
            PrintSheet()
                .presentationDetents([.medium, .large])
        case .profile:
            ProfileEditorView()
        case .personas:
            PersonaListView()
        }
    }

    /// Only the Card tab presents these sheets; dismissing clears the route.
    private var cardSheet: Binding<Sheet?> {
        Binding(
            get: { model.route.tab == .card ? model.route.sheet : nil },
            set: { value in
                if value == nil {
                    model.route.sheet = nil
                }
            })
    }

    // MARK: - Rendering

    nonisolated struct Rendered {
        var card: Card?
        var code: QRCode?
        var budget: Budget?
        /// The file-form URL and bytes offered by the share menu. A `URL`,
        /// not a string: a string goes onto the share sheet as text, and the
        /// receiving app's data detectors linkify `hatband.link` and drop the
        /// fragment, so the card arrives as the bare site.
        var fileURL: URL?
        var fileBytes: [UInt8]?
        var problem: String?
    }

    /// Everything the shown code depends on: the selected persona's card
    /// content, and the identity that signs it. Without the identity, a seed
    /// read that failed at launch and succeeded on a later activation left
    /// the tab on "No identity", since nothing else in the key had changed.
    nonisolated struct RenderKey: Equatable {
        var budget: BudgetKey?
        var identity: Identity?
    }

    private var renderKey: RenderKey {
        CardView.renderKey(model)
    }

    static func renderKey(_ model: AppModel) -> RenderKey {
        RenderKey(budget: model.selectedPersona.map { model.budgetKey(for: $0) }, identity: model.signingIdentity)
    }

    /// The full-QR card of the selected persona and its code, plus the
    /// file card behind the share menu.
    private func rendered() -> Rendered {
        guard let persona = selected else { return Rendered(problem: String(localized: "Add a persona to show a card.")) }
        do {
            let card = try model.card(for: persona, form: .fullQR)
            let code = try Budget.qrCode(for: card, form: .fullQR)
            let file = try model.card(for: persona, form: .file)
            return Rendered(card: card, code: code, budget: Budget(card: card),
                            fileURL: URL(string: HB1.url(for: file)), fileBytes: HB1.fileBytes(for: file), problem: nil)
        } catch {
            return Rendered(problem: AppError(error).message)
        }
    }

    /// Whether the screen is at full brightness now, from the state below.
    private var fullBrightness: Bool {
        CardView.wantsFullBrightness(
            phase: scenePhase, visible: visible, covered: model.covered,
            presenting: model.route.sheet != nil || model.pendingReview != nil
                || model.pendingImport != nil || model.changingPhonesPrompt)
    }

    /// Full brightness is for a code someone is reading: this tab on screen,
    /// the scene active, the code not covered, and nothing presented over it.
    /// Anything else gives the screen back.
    ///
    /// `.inactive` counts as leaving. It is the last moment iOS still takes a
    /// brightness write: by `.background` the write is dropped, which is how
    /// the screen stayed at full after Hatband closed. It also precedes a
    /// Face ID prompt, but the code is covered then too.
    nonisolated static func wantsFullBrightness(phase: ScenePhase, visible: Bool,
                                                covered: Bool, presenting: Bool) -> Bool {
        visible && phase == .active && !covered && !presenting
    }

    /// A file name from a card name: slashes and colons become dashes.
    static func fileBase(_ name: String) -> String {
        let cleaned = String(name.map { $0 == "/" || $0 == ":" ? "-" : $0 })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "card" : cleaned
    }
}

/// SVG, PNG and PDF of the code on show, rendered once when the sheet
/// appears and offered through the share sheet.
@MainActor private struct PrintSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var files: Files?
    @State private var problem: String?

    private struct Files {
        var svg: SVGFile
        var png: PNGFile?
        var pdf: PDFFile?
    }

    var body: some View {
        NavigationStack {
            List {
                if let files {
                    Section {
                        ShareLink(item: files.svg, preview: SharePreview(files.svg.name)) {
                            Label("SVG", systemImage: "square.on.square")
                        }
                        if let png = files.png {
                            ShareLink(item: png, preview: SharePreview(png.name)) {
                                Label("PNG, 1024 pixels", systemImage: "photo")
                            }
                        }
                        if let pdf = files.pdf {
                            ShareLink(item: pdf, preview: SharePreview(pdf.name)) {
                                Label("PDF card", systemImage: "doc.richtext")
                            }
                        }
                    } footer: {
                        Text("Rendered on this iPhone. Each file carries the full signed card.")
                    }
                } else if let problem {
                    Text(problem)
                } else {
                    ProgressView()
                }
            }
            .grounded()
            .navigationTitle("Print")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .close) {
                        dismiss()
                    }
                }
            }
        }
        .onAppear {
            render()
        }
    }

    private func render() {
        guard files == nil else { return }
        guard let persona = model.selectedPersona else {
            problem = String(localized: "Add a persona to print a card.")
            return
        }
        do {
            let card = try model.card(for: persona, form: .fullQR)
            guard let code = try Budget.qrCode(for: card, form: .fullQR) else {
                problem = String(localized: "This card is too big for a QR code. Share it as a file instead.")
                return
            }
            let base = CardView.fileBase(card.name ?? persona.label)
            let png = PrintExport.png(code).map { PNGFile(bytes: $0, name: base + ".png") }
            let pdf = PrintExport.pdf(code: code, name: card.name, company: card.company, color: card.color)
                .map { PDFFile(bytes: $0, name: base + ".pdf") }
            files = Files(svg: SVGFile(bytes: PrintExport.svg(code), name: base + ".svg"), png: png, pdf: pdf)
        } catch {
            problem = AppError(error).message
        }
    }
}
