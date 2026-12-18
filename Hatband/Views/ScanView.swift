import Accessibility
import HatbandCore
import PhotosUI
import SwiftUI
import UIKit
import Vision
import VisionKit

/// The scan sheet: the camera when the data scanner is supported and
/// available, a photo otherwise; a photo is always offered for screenshots.
/// A Hatband card, a vCard or MECARD QR, or a paper card: the last is a
/// still from the same camera (or a photo) whose text Vision reads on the
/// phone, after which the image is let go. The payload reaches the model
/// after the sheet is gone, so the review sheet never competes with this
/// one.
@MainActor struct ScanView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var permission: Bool?
    @State private var photoItem: PhotosPickerItem?
    @State private var paperItem: PhotosPickerItem?
    @State private var found: Found?
    @State private var recognitions = 0
    @State private var problem: String?
    @State private var reading = false
    @State private var scannerControl = ScannerControl()

    /// What ends the scan, delivered when the sheet has gone.
    private enum Found {
        case hatband(String, CardSource)
        case foreign(ForeignDraft, CardSource)
    }

    init() {}

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Scan")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .close) {
                            dismiss()
                        }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        PhotosPicker(selection: $photoItem, matching: .images) {
                            Label("From Photo", systemImage: "photo")
                        }
                    }
                }
        }
        .task {
            permission = await CameraPermission.ensure()
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                await scan(item)
            }
        }
        .onChange(of: paperItem) { _, item in
            guard let item else { return }
            Task {
                await readPaperCard(item)
            }
        }
        .sensoryFeedback(.success, trigger: recognitions)
        .onDisappear {
            if let found {
                deliver(found)
            }
        }
    }

    @ViewBuilder private var content: some View {
        VStack(spacing: 16) {
            switch permission {
            case nil:
                ProgressView()
            case false?:
                denied
            case true?:
                if ScanView.cameraScannerRuns {
                    ScannerView(onScan: { recognised($0, source: .scan) },
                                onUnavailable: { problem = ScanView.unavailableText($0) },
                                control: scannerControl)
                } else {
                    Image(systemName: "photo.on.rectangle")
                        .font(.largeTitle)
                        .foregroundStyle(Theme.tertiary)
                        .accessibilityHidden(true)
                    Text("The camera scanner is not available here. Pick a photo of the code instead.")
                        .multilineTextAlignment(.center)
                        .padding()
                }
            }
            if let problem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(Theme.danger)
                    .padding(.horizontal)
            }
            if permission != nil {
                paperCardPanel
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.ground)
    }

    private static var cameraScannerRuns: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    /// A paper card has no code to scan: photograph it with the same camera,
    /// or pick a photo of it. Either way the image is read here and dropped.
    private var paperCardPanel: some View {
        VStack(spacing: 10) {
            if reading {
                ProgressView("Reading the card…")
            } else {
                if permission == true, ScanView.cameraScannerRuns {
                    Button {
                        Task {
                            await photographPaperCard()
                        }
                    } label: {
                        Label("Photograph a Paper Card", systemImage: "camera.viewfinder")
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.ink)
                    .accessibilityHint("Takes one photo of the card in view and reads its text on this iPhone.")
                }
                PhotosPicker(selection: $paperItem, matching: .images) {
                    Label("Paper Card from a Photo", systemImage: "photo.on.rectangle")
                }
                .buttonStyle(.bordered)
                .tint(Theme.ink)
            }
            Text("The photo is read on this iPhone and thrown away at once. Hatband never keeps it.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    private var denied: some View {
        VStack(spacing: 12) {
            Image(systemName: "camera")
                .font(.largeTitle)
                .foregroundStyle(Theme.tertiary)
                .accessibilityHidden(true)
            Text("Hatband uses the camera only to read a card: its QR code, or the text of a paper card.")
                .multilineTextAlignment(.center)
            if let url = URL(string: UIApplication.openSettingsURLString) {
                Link(destination: url) {
                    Label("Allow the Camera in Settings", systemImage: "gear")
                        .underline()
                }
            }
            Text("Or pick a photo of the code.")
                .foregroundStyle(.secondary)
        }
        .padding()
    }

    /// True when the payload was a card, Hatband's or a contact card, which
    /// is what ends the scan. A QR that is not one says so here and leaves
    /// the camera running: closing the sheet to raise an alert on another
    /// tab made a poster or a Wi-Fi code into a four-tap detour. A contact
    /// card that cannot be read says why, the same way.
    @discardableResult private func recognised(_ text: String, source: CardSource) -> Bool {
        guard found == nil else { return false }
        switch ScanPayload.classify(text) {
        case .hatband:
            finish(.hatband(text, source))
        case .contact(let contact):
            finish(.foreign(ForeignDraft(contact: contact), .vcardQR))
        case .refused(let message):
            problem = message
            return false
        }
        return true
    }

    private func finish(_ result: Found) {
        problem = nil
        found = result
        recognitions += 1
        AccessibilityNotification.Announcement(String(localized: "Card found")).post()
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            dismiss()
        }
    }

    /// The guess at a paper card's fields, or a sentence when the photo held
    /// nothing that reads as a card.
    private func readPaper(_ lines: [PaperCardGuess.Line]) {
        let guess = PaperCardGuess(lines: lines)
        guard !guess.contact.isEmpty else {
            problem = String(localized: "No card text found in that photo. Try again closer, in good light.")
            return
        }
        finish(.foreign(ForeignDraft(guess: guess), .paperCard))
    }

    /// One still from the running camera, read and dropped: the image lives
    /// only inside this function.
    private func photographPaperCard() async {
        guard found == nil, !reading else { return }
        reading = true
        problem = nil
        AccessibilityNotification.Announcement(String(localized: "Reading the card")).post()
        defer { reading = false }
        let lines: [PaperCardGuess.Line]
        do {
            lines = try await TextRecognition.lines(in: try await scannerControl.capturePhoto())
        } catch {
            problem = String(localized: "The photo could not be taken. Try again.")
            return
        }
        readPaper(lines)
    }

    /// A picked photo of a paper card, read and dropped likewise.
    private func readPaperCard(_ item: PhotosPickerItem) async {
        defer { paperItem = nil }
        guard found == nil, !reading else { return }
        reading = true
        problem = nil
        defer { reading = false }
        let lines: [PaperCardGuess.Line]
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                problem = String(localized: "That photo could not be read.")
                return
            }
            lines = try await TextRecognition.lines(in: data)
        } catch {
            problem = String(localized: "That photo could not be read.")
            return
        }
        readPaper(lines)
    }

    /// Whether a scanned payload decodes as a card, without keeping it: the
    /// sheet only has to decide whether to stop scanning, and `receive`
    /// reports anything wrong with a card that does decode.
    nonisolated static func isCard(_ text: String) -> Bool {
        (try? HB1.decode(url: text)) != nil
    }

    private func deliver(_ result: Found) {
        switch result {
        case .hatband(let text, let source):
            do {
                try model.receive(text: text, source: source)
            } catch {
                model.error = AppError(error)
            }
        case .foreign(let draft, let source):
            model.receive(foreign: draft, source: source)
        }
    }

    /// `DetectBarcodesRequest` over the picked image, QR only.
    private func scan(_ item: PhotosPickerItem) async {
        defer { photoItem = nil }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                problem = String(localized: "That photo could not be read.")
                return
            }
            guard let payload = try await ScanView.qrPayload(in: data) else {
                problem = String(localized: "No QR code in that photo.")
                return
            }
            recognised(payload, source: .photo)
        } catch {
            problem = String(localized: "That photo could not be read.")
        }
    }

    /// The first QR code's text in an encoded image, or nil.
    nonisolated static func qrPayload(in data: Data) async throws -> String? {
        var request = DetectBarcodesRequest()
        request.symbologies = [.qr]
        let observations = try await request.perform(on: data, orientation: nil)
        return observations.compactMap { $0.payloadString }.first
    }

    /// What the sheet says when the data scanner cannot run. The photo
    /// path is always open, so every line ends by pointing at it.
    nonisolated static func unavailableText(_ error: any Error) -> String {
        if let reason = error as? DataScannerViewController.ScanningUnavailable {
            switch reason {
            case .cameraRestricted:
                return String(localized: "The camera is restricted on this iPhone. Pick a photo of the code instead.")
            case .unsupported:
                return String(localized: "The camera scanner is not available here. Pick a photo of the code instead.")
            @unknown default:
                break
            }
        }
        return String(localized: "The camera could not start. Pick a photo of the code instead.")
    }
}
