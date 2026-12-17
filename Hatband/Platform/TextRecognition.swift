import CoreGraphics
import Foundation
import HatbandCore
import ImageIO
import UIKit
import Vision

/// The text on a photographed paper card, read on this phone by Vision's
/// `RecognizeTextRequest`. Nothing is sent anywhere and nothing is written:
/// the image arrives in memory, is read, and is let go by the caller as
/// soon as this returns.
nonisolated enum TextRecognition {
    /// The lines of `image`, top to bottom, for `PaperCardGuess`.
    static func lines(in image: CGImage, orientation: CGImagePropertyOrientation) async throws -> [PaperCardGuess.Line] {
        PaperCardLines.lines(try await request().perform(on: image, orientation: orientation).compactMap(observed))
    }

    /// The lines of an encoded image, as a photo library item arrives. Its
    /// own orientation tag is honoured.
    static func lines(in data: Data) async throws -> [PaperCardGuess.Line] {
        PaperCardLines.lines(try await request().perform(on: data, orientation: nil).compactMap(observed))
    }

    /// A camera still. UIKit keeps the orientation beside the pixels, so it
    /// is passed on rather than drawn in.
    @MainActor static func lines(in image: UIImage) async throws -> [PaperCardGuess.Line] {
        guard let cgImage = image.cgImage else { return [] }
        return try await lines(in: cgImage, orientation: CGImagePropertyOrientation(image.imageOrientation))
    }

    /// Accurate, and without language correction: a card is mostly names,
    /// numbers and addresses, which a dictionary would "fix" into words.
    private static func request() -> RecognizeTextRequest {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        return request
    }

    private static func observed(_ observation: RecognizedTextObservation) -> PaperCardLines.Observed? {
        guard let text = observation.topCandidates(1).first?.string else { return nil }
        let box = observation.boundingBox
        return PaperCardLines.Observed(text: text, minX: Double(box.origin.x), minY: Double(box.origin.y),
                                       height: Double(box.height))
    }
}

nonisolated extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
