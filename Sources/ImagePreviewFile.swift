import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum ImagePreviewFile {
    enum Failure: Error { case invalidImage }
    static let maxBytes = 16 * 1024 * 1024
    static let maxSourceBytes = 64 * 1024 * 1024
    static let webSafeImageTypes: Set<UTType> = [.png, .jpeg, .gif, .webP]

    static func validatedType(for data: Data, maxBytes: Int = maxBytes, maxPixels: Double = 60_000_000) -> UTType? {
        guard !data.isEmpty, data.count <= maxBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String),
              type.conforms(to: .image),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = props[kCGImagePropertyPixelWidth as String] as? NSNumber,
              let height = props[kCGImagePropertyPixelHeight as String] as? NSNumber,
              width.doubleValue > 0, height.doubleValue > 0,
              width.doubleValue * height.doubleValue <= maxPixels else {
            return nil
        }
        return type
    }

    // Validate the real image format and pixel dimensions, not the web-provided MIME type.
    // Preserve original available bytes (including orientation and animation).
    static func create(base64: String) throws -> URL {
        guard base64.utf8.count <= 22_369_624,
              let data = Data(base64Encoded: base64),
              let type = validatedType(for: data),
              let ext = type.preferredFilenameExtension else {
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

    /// Preserves web-compatible images (PNG, JPEG, GIF, WebP) byte-for-byte when within
    /// limits, and normalizes non-web formats (such as HEIC/TIFF/BMP) or oversized images
    /// into an orientation-applied, metadata-stripped PNG or JPEG accepted by ChatGPT Web.
    static func normalizeForWebAttachment(_ data: Data, maxOutputBytes: Int = maxBytes,
                                          maxDimension: Int = 2560) -> (data: Data, type: UTType)? {
        guard maxOutputBytes > 0, !data.isEmpty, data.count <= maxSourceBytes else { return nil }
        if data.count <= maxOutputBytes,
           let type = validatedType(for: data, maxBytes: maxOutputBytes),
           webSafeImageTypes.contains(type) {
            return (data, type)
        }
        return autoreleasepool {
            guard let type = validatedType(for: data, maxBytes: maxSourceBytes, maxPixels: 120_000_000),
                  type.conforms(to: .image),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: max(64, maxDimension),
                    kCGImageSourceShouldCacheImmediately: true
                  ] as CFDictionary) else { return nil }
            let alpha = image.alphaInfo
            let hasAlpha = alpha == .first || alpha == .last ||
                alpha == .premultipliedFirst || alpha == .premultipliedLast || alpha == .alphaOnly
            if hasAlpha, let png = encodePNG(image, maxBytes: min(maxOutputBytes, 12 * 1024 * 1024)) {
                return (png, .png)
            }
            guard let jpeg = encodeJPEG(image, maxBytes: min(maxOutputBytes, 8 * 1024 * 1024)) else { return nil }
            return (jpeg, .jpeg)
        }
    }

    static func encodePNG(_ image: CGImage, maxBytes: Int = maxBytes) -> Data? {
        let result = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(result as CFMutableData, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination), result.length > 0, result.length <= maxBytes else { return nil }
        return result as Data
    }

    static func encodeJPEG(_ image: CGImage, maxBytes: Int = 8 * 1024 * 1024) -> Data? {
        for quality in [0.94, 0.85, 0.70] {
            let result = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(result as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            if CGImageDestinationFinalize(destination), result.length > 0, result.length <= maxBytes {
                return result as Data
            }
        }
        return nil
    }

    struct SharedFilePayload {
        let name: String
        let mime: String
        let base64: String
    }

    enum AttachmentError: Error, Equatable {
        case unavailable
        case tooLarge
        case unsupported
    }

    struct PreparedAttachment: Equatable {
        let name: String
        let mime: String
        let data: Data
    }

    /// Reads and validates a local file (e.g., from Downloads) for attaching into ChatGPT Web.
    /// Rejects symlinks, non-regular files, and oversized payloads; normalizes non-web images.
    static func prepareAttachmentFile(at url: URL, maxOutputBytes: Int = maxBytes) throws -> PreparedAttachment {
        guard maxOutputBytes > 0 else { throw AttachmentError.tooLarge }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let values: URLResourceValues
        do {
            values = try url.resourceValues(forKeys: keys)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            throw AttachmentError.unavailable
        } catch {
            throw AttachmentError.unavailable
        }
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let fileSize = values.fileSize, fileSize > 0 else {
            throw AttachmentError.unsupported
        }
        let declaredType = UTType(filenameExtension: url.pathExtension) ?? .data
        let isRasterImage = declaredType.conforms(to: .image) && !declaredType.conforms(to: .svg)
        let sourceLimit = isRasterImage ? maxSourceBytes : maxOutputBytes
        guard fileSize <= sourceLimit else { throw AttachmentError.tooLarge }
        let rawData: Data
        do {
            rawData = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            throw AttachmentError.unavailable
        } catch {
            throw AttachmentError.unsupported
        }
        guard !rawData.isEmpty else { throw AttachmentError.unsupported }
        guard rawData.count <= sourceLimit else { throw AttachmentError.tooLarge }

        var filename = url.lastPathComponent
        if filename.isEmpty || filename == "/" || filename == "." || filename == ".." {
            filename = "Attachment"
        }

        if isRasterImage {
            guard let normalized = normalizeForWebAttachment(rawData, maxOutputBytes: maxOutputBytes) else {
                throw rawData.count > maxOutputBytes ? AttachmentError.tooLarge : AttachmentError.unsupported
            }
            let ext = url.pathExtension
            if let preferred = normalized.type.preferredFilenameExtension {
                if ext.isEmpty {
                    filename += "." + preferred
                } else if let existingType = UTType(filenameExtension: ext), existingType != normalized.type {
                    let stem = url.deletingPathExtension().lastPathComponent
                    filename = (stem.isEmpty ? "Attachment" : stem) + "." + preferred
                }
            }
            let mime = normalized.type.preferredMIMEType ?? "image/jpeg"
            return PreparedAttachment(name: filename, mime: mime, data: normalized.data)
        }

        guard rawData.count <= maxOutputBytes else { throw AttachmentError.tooLarge }
        let mime = declaredType.preferredMIMEType ?? "application/octet-stream"
        return PreparedAttachment(name: filename, mime: mime, data: rawData)
    }

    private static func utf8FilesystemByteCount(_ value: String) -> Int {
        max(value.utf8.count, value.decomposedStringWithCanonicalMapping.utf8.count)
    }

    private static func truncateFilenameComponent(_ value: String, maxCharacters: Int, maxUTF8Bytes: Int) -> String {
        var result = ""
        var chars = 0
        var bytes = 0
        for ch in value {
            let chBytes = utf8FilesystemByteCount(String(ch))
            if chars + 1 > maxCharacters || bytes + chBytes > maxUTF8Bytes { break }
            result.append(ch)
            chars += 1
            bytes += chBytes
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func sanitizedSharedFilename(_ raw: String, mime: String, index: Int) -> String {
        let space: UnicodeScalar = " "
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(raw.unicodeScalars.count)
        for scalar in raw.unicodeScalars {
            scalars.append(CharacterSet.controlCharacters.contains(scalar) ? space : scalar)
        }
        let normalized = String(scalars)
            .replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var name = (normalized as NSString).lastPathComponent
        while let first = name.first, first == "." || first.isWhitespace {
            name.removeFirst()
        }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = "Shared-\(index + 1)"
        if name.isEmpty || name == "/" || name == "." || name == ".." {
            name = fallback
        }
        if (name as NSString).pathExtension.isEmpty,
           let type = UTType(mimeType: mime),
           let ext = type.preferredFilenameExtension {
            name += "." + ext
        }
        let maxChars = 180
        let maxBytes = 200
        guard name.count > maxChars || utf8FilesystemByteCount(name) > maxBytes else { return name }
        let ext = (name as NSString).pathExtension
        let extBytes = utf8FilesystemByteCount(ext)
        if !ext.isEmpty, ext.count <= 20, extBytes <= 32 {
            let stem = (name as NSString).deletingPathExtension
            let shortened = truncateFilenameComponent(
                stem,
                maxCharacters: max(1, maxChars - ext.count - 1),
                maxUTF8Bytes: max(1, maxBytes - extBytes - 1)
            )
            let resolvedStem = shortened.isEmpty ? fallback : shortened
            return resolvedStem + "." + ext
        }
        let shortened = truncateFilenameComponent(name, maxCharacters: maxChars, maxUTF8Bytes: maxBytes)
        return shortened.isEmpty ? fallback : shortened
    }

    static func stageSharedFiles(_ items: [SharedFilePayload]) -> (urls: [URL], folder: URL)? {
        guard !items.isEmpty, items.count <= 4 else { return nil }
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("ChatGPTShare-" + UUID().uuidString, isDirectory: true)
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            var urls: [URL] = []
            var totalBytes = 0
            for (index, item) in items.enumerated() {
                guard item.base64.utf8.count <= 22_369_624,
                      let data = Data(base64Encoded: item.base64),
                      !data.isEmpty,
                      data.count <= maxBytes - totalBytes else {
                    try? manager.removeItem(at: folder)
                    return nil
                }
                totalBytes += data.count
                let safeName = sanitizedSharedFilename(item.name, mime: item.mime, index: index)
                var destination = folder.appendingPathComponent(safeName)
                if manager.fileExists(atPath: destination.path) {
                    let stem = destination.deletingPathExtension().lastPathComponent
                    let ext = destination.pathExtension
                    var suffix = index + 1
                    repeat {
                        destination = folder.appendingPathComponent("\(stem)-\(suffix)" + (ext.isEmpty ? "" : ".\(ext)"))
                        suffix += 1
                    } while manager.fileExists(atPath: destination.path)
                }
                #if os(iOS)
                try data.write(to: destination, options: [.atomic, .completeFileProtection])
                #else
                try data.write(to: destination, options: .atomic)
                #endif
                urls.append(destination)
            }
            return (urls, folder)
        } catch {
            try? manager.removeItem(at: folder)
            return nil
        }
    }

    /// Reclaim orphaned staging folders left behind if the process was terminated mid-preview/download.
    static func sweepStaleTemporaryItems(olderThan age: TimeInterval = 3600) {
        let manager = FileManager.default
        let cutoff = Date().addingTimeInterval(-max(60, age))
        let prefixes = ["ChatGPTPreview-", "ChatGPTDownload-", "ChatGPTShare-"]
        guard let entries = try? manager.contentsOfDirectory(
            at: manager.temporaryDirectory,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        for entry in entries {
            let name = entry.lastPathComponent
            guard prefixes.contains(where: { name.hasPrefix($0) }),
                  let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .creationDateKey]),
                  values.isDirectory == true else { continue }
            let timestamp = values.contentModificationDate ?? values.creationDate ?? .distantPast
            if timestamp < cutoff {
                try? manager.removeItem(at: entry)
            }
        }
    }
}

