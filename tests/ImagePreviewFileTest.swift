import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

@main
struct ImagePreviewFileTest {
    private static func makeTIFF(width: Int, height: Int, alpha: UInt8) throws -> Data {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            pixels[index] = 220
            pixels[index + 1] = 90
            pixels[index + 2] = 40
            pixels[index + 3] = alpha
        }
        let space = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            fatalError("Could not build test CGImage")
        }
        let encoded = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(encoded as CFMutableData, UTType.tiff.identifier as CFString, 1, nil) else {
            fatalError("Could not build TIFF destination")
        }
        CGImageDestinationAddImage(destination, image, nil)
        precondition(CGImageDestinationFinalize(destination))
        return encoded as Data
    }

    static func main() throws {
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aS1sAAAAASUVORK5CYII="
        let rawPNG = Data(base64Encoded: png)!
        let file = try ImagePreviewFile.create(base64: png)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        precondition(file.pathExtension == "png")
        let data = try Data(contentsOf: file)
        precondition(data == rawPNG)
        precondition(CGImageSourceCreateWithURL(file as CFURL, nil) != nil)

        // Web-safe PNG within budget is preserved byte-for-byte.
        let passthrough = ImagePreviewFile.normalizeForWebAttachment(rawPNG)
        precondition(passthrough?.type == .png && passthrough?.data == rawPNG)

        // Non-web TIFF with transparency normalizes to PNG; opaque large TIFF normalizes and downscales.
        let translucentTIFF = try makeTIFF(width: 64, height: 64, alpha: 128)
        let normalizedTranslucent = ImagePreviewFile.normalizeForWebAttachment(translucentTIFF)
        precondition(normalizedTranslucent?.type == .png)
        precondition(ImagePreviewFile.validatedType(for: normalizedTranslucent!.data) == .png)

        let oversizedOpaqueTIFF = try makeTIFF(width: 1600, height: 900, alpha: 255)
        let normalizedBounded = ImagePreviewFile.normalizeForWebAttachment(oversizedOpaqueTIFF, maxOutputBytes: 512 * 1024, maxDimension: 640)
        precondition(normalizedBounded != nil)
        precondition(normalizedBounded!.data.count <= 512 * 1024)
        if let source = CGImageSourceCreateWithData(normalizedBounded!.data as CFData, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
           let width = props[kCGImagePropertyPixelWidth as String] as? NSNumber,
           let height = props[kCGImagePropertyPixelHeight as String] as? NSNumber {
            precondition(width.intValue <= 640 && height.intValue <= 640)
        } else {
            fatalError("Normalized image properties unreadable")
        }

        // Stale temporary folder sweep removes only aged wrapper staging directories.
        let manager = FileManager.default
        let staleFolder = manager.temporaryDirectory.appendingPathComponent("ChatGPTPreview-stale-\(UUID().uuidString)", isDirectory: true)
        let freshFolder = manager.temporaryDirectory.appendingPathComponent("ChatGPTPreview-fresh-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: staleFolder, withIntermediateDirectories: true)
        try manager.createDirectory(at: freshFolder, withIntermediateDirectories: true)
        defer {
            try? manager.removeItem(at: staleFolder)
            try? manager.removeItem(at: freshFolder)
        }
        try manager.setAttributes([.modificationDate: Date().addingTimeInterval(-7200)], ofItemAtPath: staleFolder.path)
        ImagePreviewFile.sweepStaleTemporaryItems(olderThan: 3600)
        precondition(!manager.fileExists(atPath: staleFolder.path))
        precondition(manager.fileExists(atPath: freshFolder.path))

        // Shared file staging sanitizes path traversal and enforces bounds.
        let staged = ImagePreviewFile.stageSharedFiles([
            .init(name: "../../report", mime: "text/plain", base64: Data("hello".utf8).base64EncodedString()),
            .init(name: "report.txt", mime: "text/plain", base64: Data("world".utf8).base64EncodedString())
        ])
        precondition(staged != nil && staged!.urls.count == 2)
        defer { if let folder = staged?.folder { try? manager.removeItem(at: folder) } }
        precondition(staged!.urls[0].deletingLastPathComponent() == staged!.folder)
        precondition(staged!.urls[0].lastPathComponent == "report.txt")
        precondition(staged!.urls[1].lastPathComponent == "report-2.txt")
        let colliding = ImagePreviewFile.stageSharedFiles(
            ["report.txt", "report-3.txt", "report.txt"].enumerated().map { index, name in
                .init(name: name, mime: "text/plain", base64: Data([UInt8(index)]).base64EncodedString())
            }
        )
        defer { if let folder = colliding?.folder { try? manager.removeItem(at: folder) } }
        precondition(colliding != nil)
        let distinct = colliding!.urls
        precondition(Set(distinct).count == 3)
        let contents = try distinct.map { try Data(contentsOf: $0) }
        precondition(contents == [Data([0]), Data([1]), Data([2])])
        precondition(ImagePreviewFile.stageSharedFiles([
            .init(name: "bad.bin", mime: "application/octet-stream", base64: "%%%")
        ]) == nil)

        for invalid in ["", "not-base64!", Data("not an image".utf8).base64EncodedString()] {
            do {
                let unexpected = try ImagePreviewFile.create(base64: invalid)
                try? FileManager.default.removeItem(at: unexpected.deletingLastPathComponent())
                fatalError("Invalid input was accepted")
            } catch ImagePreviewFile.Failure.invalidImage {
                // Expected rejection.
            }
        }

        // Local file attachment preparation: passthrough, image transcode + extension rewrite, symlink & limit rejection.
        let attachDir = manager.temporaryDirectory.appendingPathComponent("AttachTest-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: attachDir, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: attachDir) }

        let txtURL = attachDir.appendingPathComponent("notes.txt")
        try Data("hello attachment".utf8).write(to: txtURL)
        let preparedTxt = try ImagePreviewFile.prepareAttachmentFile(at: txtURL)
        precondition(preparedTxt.name == "notes.txt" && preparedTxt.mime == "text/plain" && preparedTxt.data == Data("hello attachment".utf8))

        let svgURL = attachDir.appendingPathComponent("diagram.svg")
        let svgBytes = Data("<svg xmlns=\"http://www.w3.org/2000/svg\"></svg>".utf8)
        try svgBytes.write(to: svgURL)
        let preparedSVG = try ImagePreviewFile.prepareAttachmentFile(at: svgURL)
        precondition(preparedSVG.name == "diagram.svg" && preparedSVG.mime == "image/svg+xml" && preparedSVG.data == svgBytes)
        do {
            _ = try ImagePreviewFile.prepareAttachmentFile(at: svgURL, maxOutputBytes: 8)
            fatalError("Oversized SVG must be rejected")
        } catch ImagePreviewFile.AttachmentError.tooLarge {}

        let tiffURL = attachDir.appendingPathComponent("scan.tiff")
        try translucentTIFF.write(to: tiffURL)
        let preparedTiff = try ImagePreviewFile.prepareAttachmentFile(at: tiffURL)
        precondition(preparedTiff.name == "scan.png" && preparedTiff.mime == "image/png")
        precondition(ImagePreviewFile.validatedType(for: preparedTiff.data) == .png)

        let emptyURL = attachDir.appendingPathComponent("empty.txt")
        try Data().write(to: emptyURL)
        do {
            _ = try ImagePreviewFile.prepareAttachmentFile(at: emptyURL)
            fatalError("Empty file must be rejected")
        } catch ImagePreviewFile.AttachmentError.unsupported {}

        let linkURL = attachDir.appendingPathComponent("link.txt")
        try manager.createSymbolicLink(at: linkURL, withDestinationURL: txtURL)
        do {
            _ = try ImagePreviewFile.prepareAttachmentFile(at: linkURL)
            fatalError("Symlink must be rejected")
        } catch ImagePreviewFile.AttachmentError.unsupported {}

        do {
            _ = try ImagePreviewFile.prepareAttachmentFile(at: txtURL, maxOutputBytes: 4)
            fatalError("Oversized file must be rejected")
        } catch ImagePreviewFile.AttachmentError.tooLarge {}

        do {
            _ = try ImagePreviewFile.prepareAttachmentFile(at: attachDir.appendingPathComponent("missing.txt"))
            fatalError("Missing file must throw unavailable")
        } catch ImagePreviewFile.AttachmentError.unavailable {}

        print("Native ImageIO validation, attachment normalization, temp sweep and invalid-input rejection: PASS")
    }
}
