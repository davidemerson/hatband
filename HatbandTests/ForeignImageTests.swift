import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import HatbandCore
import SwiftUI
import Testing
import UIKit
@testable import Hatband

/// Images made here and read back the way the scan sheet reads them: a QR
/// code's payload into `ScanPayload` and the review, and a printed business
/// card through `TextRecognition`, Vision's text recognition on the device,
/// into `PaperCardGuess`.
@MainActor struct ForeignImageTests {
    nonisolated enum Failure: Error {
        case render
    }

    /// A QR code of `text`, ten pixels a module with a quiet zone, as PNG.
    static func qrPNG(_ text: String) throws -> Data {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)) else {
            throw Failure.render
        }
        let frame = output.extent.insetBy(dx: -40, dy: -40)
        let padded = output.composited(over: CIImage(color: .white).cropped(to: frame))
        guard let cgImage = CIContext().createCGImage(padded, from: frame),
              let png = UIImage(cgImage: cgImage).pngData()
        else { throw Failure.render }
        return png
    }

    /// A business card, black on white, 1050 by 600 pixels: a company line,
    /// a large name, a title and three lines of detail.
    static func businessCardPNG() throws -> Data {
        let size = CGSize(width: 1050, height: 600)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let lines: [(String, UIFont)] = [
                ("Freeman's Journal", .systemFont(ofSize: 34, weight: .medium)),
                ("Leopold Bloom", .systemFont(ofSize: 66, weight: .bold)),
                ("Advertisement Canvasser", .systemFont(ofSize: 32)),
                ("T: +353 87 123 4567", .systemFont(ofSize: 30)),
                ("bloom@freemansjournal.ie", .systemFont(ofSize: 30)),
                ("www.freemansjournal.ie", .systemFont(ofSize: 30)),
            ]
            var y: CGFloat = 48
            for (text, font) in lines {
                let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.black])
                attributed.draw(at: CGPoint(x: 70, y: y))
                y += font.lineHeight + 22
            }
        }
        guard let png = image.pngData() else { throw Failure.render }
        return png
    }

    /// The QR's text. `DetectBarcodesRequest`, which the photo path uses,
    /// cannot create its detector in the simulator ("Failed to create
    /// barcode detector"), so the payload is read with CoreImage's detector
    /// here and the path from payload to review is what is tested; the
    /// Vision request itself is checked on a phone.
    static func qrText(_ png: Data) throws -> String? {
        guard let image = CIImage(data: png),
              let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                        options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        else { throw Failure.render }
        return detector.features(in: image).compactMap { ($0 as? CIQRCodeFeature)?.messageString }.first
    }

    @Test func aVCardQRReadsAsAContact() throws {
        let vcard = "BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Molly Bloom\r\nORG:Gaiety Theatre\r\nTEL;TYPE=CELL:+353 87 765 4321\r\nEMAIL:molly@example.ie\r\nEND:VCARD\r\n"
        let payload = try #require(try ForeignImageTests.qrText(try ForeignImageTests.qrPNG(vcard)))
        #expect(payload == vcard)
        guard case .contact(let contact) = ScanPayload.classify(payload) else {
            Issue.record("a vCard QR must read as a contact, got \(ScanPayload.classify(payload))")
            return
        }
        let review = Review.make(foreign: ForeignDraft(contact: contact), source: .vcardQR, people: [],
                                 personaID: [1, 2, 3, 4, 5, 6, 7, 8], issuedDay: 1)
        #expect(review.card.name == "Molly Bloom")
        #expect(review.card.company == "Gaiety Theatre")
        #expect(review.card.phone == "+353877654321")
        #expect(review.card.email == "molly@example.ie")
        #expect(review.signature == .unsigned)
    }

    @Test func aMECARDQRAndAWiFiQRAreToldApart() throws {
        let mecard = try #require(try ForeignImageTests.qrText(try ForeignImageTests.qrPNG("MECARD:N:Bloom,Leopold;EMAIL:bloom@example.ie;;")))
        guard case .contact(let contact) = ScanPayload.classify(mecard) else {
            Issue.record("a MECARD QR must read as a contact")
            return
        }
        #expect(contact.name == "Leopold Bloom")
        let wifi = try #require(try ForeignImageTests.qrText(try ForeignImageTests.qrPNG("WIFI:S:Ormond;T:WPA;P:sirens;;")))
        #expect(ScanPayload.classify(wifi) == .refused(ScanPayload.notACard))
    }

    /// The whole paper path short of the camera: pixels to Vision's lines,
    /// lines to a guess, the guess to the review's draft.
    @Test func aPrintedCardIsReadOnTheDevice() async throws {
        let lines = try await TextRecognition.lines(in: try ForeignImageTests.businessCardPNG())
        #expect(lines.count >= 5, "\(lines.map(\.text))")
        #expect(lines.first?.text.contains("Freeman") == true, "top to bottom: \(lines.map(\.text))")
        let guess = PaperCardGuess(lines: lines)
        #expect(guess.names.first?.value == "Leopold Bloom", "\(lines.map(\.text))")
        #expect(guess.emails.map(\.value).contains("bloom@freemansjournal.ie"), "\(lines.map(\.text))")
        let draft = ForeignDraft(guess: guess)
        let card = draft.card(personaID: [1, 2, 3, 4, 5, 6, 7, 8], issuedDay: 1, limits: CardSource.paperCard.limits)
        #expect(card.name == "Leopold Bloom")
        #expect(card.phone == "+353871234567")
        #expect(card.email == "bloom@freemansjournal.ie")
    }

    @Test func aCameraStillKeepsItsOrientation() {
        #expect(CGImagePropertyOrientation(UIImage.Orientation.right) == .right)
        #expect(CGImagePropertyOrientation(UIImage.Orientation.up) == .up)
        #expect(CGImagePropertyOrientation(UIImage.Orientation.leftMirrored) == .leftMirrored)
    }
}
