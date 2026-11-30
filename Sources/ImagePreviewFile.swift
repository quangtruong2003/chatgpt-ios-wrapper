import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ImagePreviewFile {
    enum Failure: Error { case invalidImage }
    static let maxBytes = 16 * 1024 * 1024

    // Validate the real image format and pixel dimensions, not the web-provided MIME type.
    // Preserve original available bytes (including orientation and animation).
    static func create(base64: String) throws -> URL {
        guard base64.utf8.count <= 22_369_624,
              let data = Data(base64Encoded: base64),
              !data.isEmpty, data.count <= maxBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String),
              type.conforms(to: .image),
              let ext = type.preferredFilenameExtension,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = props[kCGImagePropertyPixelWidth as String] as? NSNumber,
              let height = props[kCGImagePropertyPixelHeight as String] as? NSNumber,
              width.doubleValue > 0, height.doubleValue > 0,
              width.doubleValue * height.doubleValue <= 60_000_000 else {
            throw Failure.invalidImage
        }
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("ChatGPTPreview-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Image").appendingPathExtension(ext)
        do {
            #if os(iOS)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            #else
            try data.write(to: url, options: .atomic)
            #endif
            return url
        } catch {
            try? manager.removeItem(at: folder)
            throw error
        }
    }
}

