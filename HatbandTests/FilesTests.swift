import CoreTransferable
import Foundation
import HatbandCore
import Testing
import UniformTypeIdentifiers
@testable import Hatband

struct FilesTests {
    @Test func utTypesResolve() {
        #expect(UTType.hatbandCard.identifier == "link.hatband.card")
        #expect(UTType.hatbandCard.preferredFilenameExtension == "hatband")
        #expect(UTType.hatbandExport.identifier == "link.hatband.export")
        #expect(UTType.hatbandExport.preferredFilenameExtension == "hatband-export")
    }

    /// Settings and onboarding hand a picked export to the model, which is
    /// the one place that reads it: the passphrase sheet for a file, the
    /// alert for a refusal.
    @Test func aPickedExportGoesToTheModel() throws {
        let model = try AppModel.inMemory()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".hatband-export")
        try Data([1, 2, 3]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        model.receivePickedExport(.success(url))
        #expect(model.pendingImport == Data([1, 2, 3]))
        #expect(model.error == nil)

        model.pendingImport = nil
        let refusal = CocoaError(.fileReadNoPermission)
        model.receivePickedExport(.failure(refusal))
        #expect(model.pendingImport == nil)
        #expect(model.error == .storage(refusal.localizedDescription))
    }

    @Test func transferablesKeepTheirBytes() {
        let card = CardFile(bytes: [1, 2], name: "a.hatband")
        #expect(card.bytes == [1, 2])
        #expect(card.name == "a.hatband")
        let export = ExportFile(bytes: [3], name: "b.hatband-export")
        #expect(export.bytes == [3])
        #expect(VCardFile(bytes: [], name: "c.vcf").name == "c.vcf")
        #expect(PNGFile(bytes: [], name: "d.png").name == "d.png")
        #expect(PDFFile(bytes: [], name: "e.pdf").name == "e.pdf")
        #expect(SVGFile(bytes: [], name: "f.svg").name == "f.svg")
    }

    /// Every share vends its bytes and its name, and writes nothing to disk.
    /// Signal refused a PNG, an SVG and a PDF vended as files while taking a
    /// `.hatband` through the same code; the bytes were in memory either way,
    /// so the file was only ever an extra copy to get wrong.
    @Test func sharesVendBytesAndAName() async throws {
        func check<T: Transferable>(_ item: T, bytes: [UInt8], name: String, type: UTType) async throws {
            #expect(T.exportedContentTypes() == [type], "\(name)")
            #expect(Array(try await item.exported(as: type)) == bytes, "\(name)")
            let provider = NSItemProvider()
            provider.register(item)
            #expect(provider.registeredTypeIdentifiers == [type.identifier], "\(name)")
            #expect(provider.suggestedName == name, "\(name)")
        }
        let temporary = FileManager.default.temporaryDirectory.path
        let before = Set((try? FileManager.default.contentsOfDirectory(atPath: temporary)) ?? [])
        try await check(CardFile(bytes: [1, 2, 3], name: "a.hatband"), bytes: [1, 2, 3], name: "a.hatband", type: .hatbandCard)
        try await check(PNGFile(bytes: [4, 5], name: "b.png"), bytes: [4, 5], name: "b.png", type: .png)
        try await check(SVGFile(bytes: [6], name: "c.svg"), bytes: [6], name: "c.svg", type: .svg)
        try await check(PDFFile(bytes: [7], name: "d.pdf"), bytes: [7], name: "d.pdf", type: .pdf)
        try await check(VCardFile(bytes: [8], name: "e.vcf"), bytes: [8], name: "e.vcf", type: .vCard)
        try await check(ExportFile(bytes: [9], name: "f.hatband-export"), bytes: [9], name: "f.hatband-export", type: .hatbandExport)
        let after = Set((try? FileManager.default.contentsOfDirectory(atPath: temporary)) ?? [])
        #expect(after.subtracting(before).filter { $0.hasPrefix(TransferredFiles.prefix) }.isEmpty,
                "a share wrote to the temporary directory")
    }

    /// The ceiling is checked before the bytes are read. A 2 GB file renamed
    /// `.hatband` used to be read whole on the main actor and jetsam killed the
    /// app, because the only cap ran after `Data(contentsOf:)` had returned.
    @Test func boundedReadRefusesWhatIsTooBig() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bounded-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let small = dir.appendingPathComponent("small.hatband")
        try Data(repeating: 0x41, count: 100).write(to: small)
        #expect(try BoundedFile.read(small, limit: BoundedFile.card).count == 100)

        let big = dir.appendingPathComponent("big.hatband")
        try Data(repeating: 0x41, count: BoundedFile.card + 1).write(to: big)
        #expect(throws: AppError.tooLarge) { try BoundedFile.read(big, limit: BoundedFile.card) }

        // Exactly at the limit is allowed; the ceiling is inclusive.
        let exact = dir.appendingPathComponent("exact.hatband")
        try Data(repeating: 0x41, count: BoundedFile.card).write(to: exact)
        #expect(try BoundedFile.read(exact, limit: BoundedFile.card).count == BoundedFile.card)
    }

    @Test func boundedLimitsMatchTheFormats() {
        #expect(BoundedFile.card == HB1.maxBytes + HB1.fileMagic.count)
        #expect(BoundedFile.export > BoundedFile.card)
    }
}

/// Builds before this one wrote `Transfer-*` directories full of plaintext
/// card bytes. Nothing writes them now, so the sweep can take them all.
@Test func sweepClearsWhatOlderBuildsLeft() throws {
    let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("sweep-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temporary) }
    func directory(_ name: String) throws -> URL {
        let url = temporary.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    let stamped = try directory(TransferredFiles.prefix + "800000000-" + UUID().uuidString)
    let unstamped = try directory(TransferredFiles.prefix + "old")
    let other = try directory("keep")
    TransferredFiles.sweep(in: temporary)
    #expect(!FileManager.default.fileExists(atPath: stamped.path))
    #expect(!FileManager.default.fileExists(atPath: unstamped.path))
    #expect(FileManager.default.fileExists(atPath: other.path), "swept something that was not ours")



}
