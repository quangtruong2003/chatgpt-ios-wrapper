import Foundation
import UIKit
import UniformTypeIdentifiers
import ImageIO

/// Reads only on an explicit paste tap. Never writes back to the system clipboard.
/// Files remain in memory and are delivered as actual File objects, not local paths.
@MainActor
enum ClipboardPayload {
    nonisolated static let maxBytes = 16 * 1024 * 1024
    nonisolated static let maxTextBytes = 1_000_000
    enum Failure: Error { case unavailable, tooLarge, unsupported }
    struct Payload {
        var text = ""
        var files: [[String: String]] = []
    }

    struct Choice {
        var title: String
        var subtitle: String
        var symbol: String
        var thumbnail: UIImage? = nil
    }

    static func describe(_ provider: NSItemProvider, index: Int) -> Choice {
        let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
        let rawName = provider.suggestedName ?? ""
        let normalizedName = rawName.replacingOccurrences(of: "\\", with: "/")
        let name = normalizedName.isEmpty ? "" : (normalizedName as NSString).lastPathComponent
        let isNamedFile = !name.isEmpty && !(name as NSString).pathExtension.isEmpty
        let isImage = types.contains { $0.conforms(to: .image) }
        let isFile = types.contains { $0.conforms(to: .fileURL) } || isNamedFile ||
            types.contains { $0.conforms(to: .data) && !$0.conforms(to: .text) && !$0.conforms(to: .url) && $0 != .data && $0 != .item }
        let kind = isImage ? "Image" : (isFile ? "File" : (types.contains { $0.conforms(to: .url) } ? "Link" : "Text"))
        let label = NSLocalizedString(kind, comment: "")
        return Choice(title: rawName.isEmpty ? label : String(name.prefix(120)),
                      subtitle: "\(index+1) · \(label)",
                      symbol: isImage ? "photo" : (isFile ? "doc" : (kind == "Link" ? "link" : "text.alignleft")))
    }

    /// Preview only after a deliberate hold, with bounded thumbnails and no
    /// persistence. A representation is never treated as a separate item.
    static func preview(_ provider: NSItemProvider, choice: Choice) async -> Choice {
        var result = choice
        if choice.symbol == "photo",
           let imageType = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) {
            let thumbnail: UIImage? = await withCheckedContinuation { continuation in
                _ = provider.loadDataRepresentation(forTypeIdentifier: imageType) { data, _ in
                    guard let data, data.count <= maxBytes else { continuation.resume(returning: nil); return }
                    DispatchQueue.global(qos: .userInitiated).async {
                        let value: UIImage? = autoreleasepool {
                            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                                    kCGImageSourceCreateThumbnailWithTransform: true,
                                    kCGImageSourceThumbnailMaxPixelSize: 56
                                  ] as CFDictionary) else { return nil }
                            return UIImage(cgImage: image, scale: 2, orientation: .up)
                        }
                        continuation.resume(returning: value)
                    }
                }
            }
            result.thumbnail = thumbnail
        } else if choice.symbol == "text.alignleft" || choice.symbol == "link" {
            let text: String? = await withCheckedContinuation { continuation in
                if provider.canLoadObject(ofClass: NSString.self) {
                    _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                        continuation.resume(returning: (object as? String).map { String($0.prefix(140)) })
                    }
                } else if provider.canLoadObject(ofClass: NSURL.self) {
                    _ = provider.loadObject(ofClass: NSURL.self) { object, _ in
                        guard let url = object as? URL, !url.isFileURL else { continuation.resume(returning: nil); return }
                        continuation.resume(returning: String(url.absoluteString.prefix(140)))
                    }
                } else { continuation.resume(returning: nil) }
            }
            if let text {
                let snippet = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                if !snippet.isEmpty { result.title = String(snippet.prefix(120)) }
            }
        } else if choice.symbol == "doc", provider.suggestedName == nil,
                  provider.canLoadObject(ofClass: NSURL.self) {
            let name: String? = await withCheckedContinuation { continuation in
                _ = provider.loadObject(ofClass: NSURL.self) { object, _ in
                    guard let url = object as? URL, url.isFileURL else { continuation.resume(returning: nil); return }
                    continuation.resume(returning: String(url.lastPathComponent.prefix(120)))
                }
            }
            if let name, !name.isEmpty { result.title = name }
        }
        return result
    }

    // Read concrete pasteboard representations too: Safari/Photos may expose
    // image bytes or UIImage alongside a URL or text alternative.
    static func providersForPasteboard(_ board: UIPasteboard) -> [NSItemProvider] {
        let providers = board.itemProviders
        // Skip synchronous XPC dictionary materialization when every item is already a file URL.
        if !providers.isEmpty, providers.allSatisfy({ provider in
            provider.registeredTypeIdentifiers.contains { UTType($0)?.conforms(to: .fileURL) == true }
        }) {
            return providers
        }
        let items = board.items
        if items.count == 1, let image = concreteImageProvider(items[0], name: providers.first?.suggestedName) {
            return [image]
        }
        if items.count <= 1, providers.count <= 1, board.hasImages,
           let image = board.image {
            return [deferredImageProvider(image, name: providers.first?.suggestedName)]
        }
        if items.count == providers.count {
            return zip(items, providers).map { item, provider in
                concreteImageProvider(item, name: provider.suggestedName) ?? provider
            }
        }
        return providers
    }

    private nonisolated static func sanitizedImageStem(_ raw: String?) -> String {
        guard let raw else { return "Clipboard" }
        let space: UnicodeScalar = " "
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(raw.unicodeScalars.count)
        for scalar in raw.unicodeScalars {
            scalars.append(CharacterSet.controlCharacters.contains(scalar) ? space : scalar)
        }
        let cleaned = String(scalars)
            .replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "Clipboard" }
        var component = (cleaned as NSString).lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !component.isEmpty, component != "/", component != ".", component != ".." else {
            return "Clipboard"
        }
        let hadLeadingDot = component.hasPrefix(".")
        // Strip only known image extensions so extensionless dotted stems (e.g. "Screenshot 10.30.00") stay intact.
        let ext = (component as NSString).pathExtension
        if !ext.isEmpty, UTType(filenameExtension: ext)?.conforms(to: .image) == true {
            component = (component as NSString).deletingPathExtension
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        while let first = component.first, first == "." || first.isWhitespace {
            component.removeFirst()
        }
        component = component.trimmingCharacters(in: .whitespacesAndNewlines)
        if hadLeadingDot && !component.contains(".") && UTType(filenameExtension: component)?.conforms(to: .image) == true {
            return "Clipboard"
        }
        if component.isEmpty || component == "/" || component == "." || component == ".." {
            return "Clipboard"
        }
        return component
    }

    private nonisolated static func imageProvider(_ data: Data, type: UTType, name: String?) -> NSItemProvider {
        let provider = NSItemProvider()
        let stem = sanitizedImageStem(name)
        provider.suggestedName = stem + "." + (type.preferredFilenameExtension ?? "png")
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }

    private nonisolated static func deferredImageProvider(_ image: UIImage, name: String? = nil) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = sanitizedImageStem(name)
        provider.registerDataRepresentation(forTypeIdentifier: UTType.image.identifier, visibility: .all) { completion in
            DispatchQueue.global(qos: .userInitiated).async {
                let encoded = autoreleasepool {
                    Self.encodeUIImageForWebAttachment(image, maxOutputBytes: maxBytes)
                }
                completion(encoded?.data, encoded == nil ? Failure.unsupported : nil)
            }
            return nil
        }
        return provider
    }

    private nonisolated static func deferredBase64ImageProvider(_ encoded: String, type: UTType) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = "Clipboard." + (type.preferredFilenameExtension ?? "png")
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { completion in
            DispatchQueue.global(qos: .userInitiated).async {
                let decoded: Data? = autoreleasepool {
                    guard let data = Data(base64Encoded: encoded),
                          !data.isEmpty,
                          let source = CGImageSourceCreateWithData(data as CFData, nil),
                          CGImageSourceGetCount(source) > 0,
                          let identifier = CGImageSourceGetType(source),
                          let actual = UTType(identifier as String),
                          actual.conforms(to: .image),
                          !actual.conforms(to: .svg) else {
                        return nil
                    }
                    return data
                }
                completion(decoded, decoded == nil ? Failure.unsupported : nil)
            }
            return nil
        }
        return provider
    }

    private nonisolated static func hasPlausibleBase64RasterImageHeader(_ encoded: Substring) -> Bool {
        let utf8 = encoded.utf8
        let totalBytes = utf8.count
        guard totalBytes >= 16, totalBytes % 4 == 0 else { return false }

        let isBase64DataByte: (UInt8) -> Bool = { byte in
            (byte >= 65 && byte <= 90) ||   // A-Z
            (byte >= 97 && byte <= 122) ||  // a-z
            (byte >= 48 && byte <= 57) ||   // 0-9
            byte == 43 ||                   // +
            byte == 47                      // /
        }

        if totalBytes > 64 {
            for byte in utf8.prefix(64) where !isBase64DataByte(byte) {
                return false
            }
        }

        var paddingCount = 0
        for byte in utf8.suffix(64) {
            if byte == 61 { // '='
                paddingCount += 1
                if paddingCount > 2 { return false }
            } else {
                if paddingCount > 0 || !isBase64DataByte(byte) { return false }
            }
        }

        let prefix48 = String(decoding: utf8.prefix(48), as: UTF8.self)
        guard let header = Data(base64Encoded: prefix48), header.count >= 12 else { return false }

        // PNG: 89 50 4E 47 0D 0A 1A 0A
        if header.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return true }
        // JPEG: FF D8 FF
        if header.starts(with: [0xFF, 0xD8, 0xFF]) { return true }
        // GIF: GIF87a / GIF89a
        if header.starts(with: [0x47, 0x49, 0x46, 0x38, 0x37, 0x61]) ||
           header.starts(with: [0x47, 0x49, 0x46, 0x38, 0x39, 0x61]) { return true }
        // RIFF/WEBP: "RIFF" (0..3) + "WEBP" (8..11)
        if header.starts(with: [0x52, 0x49, 0x46, 0x46]) &&
           header.dropFirst(8).starts(with: [0x57, 0x45, 0x42, 0x50]) { return true }
        // BMP: "BM" (42 4D)
        if header.starts(with: [0x42, 0x4D]) { return true }
        // TIFF: II*\0 (49 49 2A 00) or MM\0* (4D 4D 00 2A)
        if header.starts(with: [0x49, 0x49, 0x2A, 0x00]) ||
           header.starts(with: [0x4D, 0x4D, 0x00, 0x2A]) { return true }
        // ISO BMFF ftyp (HEIC/HEIF/AVIF): bytes 4..7 == "ftyp" (66 74 79 70)
        if header.dropFirst(4).starts(with: [0x66, 0x74, 0x79, 0x70]) { return true }

        return false
    }

    private static func concreteImageProvider(_ item: [String: Any], name: String?) -> NSItemProvider? {
        for key in item.keys.sorted() {
            guard let type = UTType(key), type.conforms(to: .image), !type.conforms(to: .svg) else { continue }
            if let data = item[key] as? Data, !data.isEmpty,
               let source = CGImageSourceCreateWithData(data as CFData, nil),
               CGImageSourceGetCount(source) > 0,
               let identifier = CGImageSourceGetType(source),
               let actual = UTType(identifier as String),
               actual.conforms(to: .image),
               !actual.conforms(to: .svg) {
                return imageProvider(data, type: actual, name: name)
            }
            if let image = item[key] as? UIImage {
                return deferredImageProvider(image, name: name)
            }
        }
        // Some producers supply a data URL as the alternate string representation.
        // Do not fetch arbitrary external URLs or convert ordinary copied links.
        for value in item.values {
            guard let string = value as? String,
                  string.utf8.count <= 22_369_624,
                  string.hasPrefix("data:image/"),
                  let comma = string.firstIndex(of: ",") else { continue }
            let header = string[..<comma].lowercased()
            guard header.hasSuffix(";base64") else { continue }
            let mime = String(header.dropFirst(5).dropLast(7))
                .split(separator: ";", maxSplits: 1)
                .first
                .map(String.init) ?? ""
            guard !mime.isEmpty, mime != "image/svg+xml" else { continue }
            let declared = UTType(mimeType: mime).flatMap { $0.conforms(to: .image) ? $0 : nil }
                ?? (mime == "image/jpg" ? .jpeg : .image)
            guard !declared.conforms(to: .svg) else { continue }
            let encoded = string[string.index(after: comma)...]
            guard !encoded.isEmpty else { continue }
            if encoded.utf8.count <= 65_536 {
                guard let data = Data(base64Encoded: String(encoded)),
                      !data.isEmpty,
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      CGImageSourceGetCount(source) > 0,
                      let identifier = CGImageSourceGetType(source),
                      let actual = UTType(identifier as String),
                      actual.conforms(to: .image),
                      !actual.conforms(to: .svg) else {
                    continue
                }
                return imageProvider(data, type: actual, name: name)
            }
            guard hasPlausibleBase64RasterImageHeader(encoded) else { continue }
            return deferredBase64ImageProvider(String(encoded), type: declared)
        }
        return nil
    }

    static func read(_ providers: [NSItemProvider]) async throws -> Payload {
        guard !providers.isEmpty else { throw Failure.unavailable }
        guard providers.count <= 12 else { throw Failure.tooLarge }
        var payload = Payload()
        var total = 0
        for provider in providers {
            try Task.checkCancellation()
            let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
            let name = provider.suggestedName ?? ""
            let hasName = !name.isEmpty && !(name as NSString).pathExtension.isEmpty
            let declaresFileURL = types.contains { $0.conforms(to: .fileURL) }
            var fileURLFailure: Error?
            if types.contains(where: { $0.conforms(to: .url) }) {
                do {
                    // Read while the provider's URL is still valid, not after its callback.
                    if let (bytes, url) = try await loadFileURL(provider) {
                        let type = UTType(filenameExtension: url.pathExtension) ?? .data
                        try await append(bytes, name: url.lastPathComponent, type: type, total: &total, payload: &payload)
                        continue
                    }
                } catch Failure.tooLarge { throw Failure.tooLarge }
                catch {
                    try Task.checkCancellation()
                    fileURLFailure = error
                }
            }
            // Prefer the actual image/file representation over alternative text or URLs.
            let binary = types.first(where: { $0.conforms(to: .image) && $0 != .image })
                ?? types.first(where: { $0.conforms(to: .image) })
                ?? types.first(where: {
                    $0.conforms(to: .data) && !$0.conforms(to: .text) &&
                    !$0.conforms(to: .url) && $0 != .data && $0 != .item
                })
                ?? (hasName ? types.first(where: { $0.conforms(to: .data) && !$0.conforms(to: .url) }) : nil)
            if let type = binary {
                do {
                    let sourceLimit = type.conforms(to: .image) ? ImagePreviewFile.maxSourceBytes : maxBytes
                    let loaded = try await loadFile(provider, type: type, limit: sourceLimit)
                    if type.conforms(to: .image) {
                        let budget = maxBytes - total
                        guard budget > 0 else { throw Failure.tooLarge }
                        let rawBytes = loaded.0
                        guard let normalized = await Task.detached(priority: .userInitiated, operation: {
                            ImagePreviewFile.normalizeForWebAttachment(rawBytes, maxOutputBytes: budget)
                        }).value else {
                            if rawBytes.count > budget { throw Failure.tooLarge }
                            throw Failure.unsupported
                        }
                        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let rawFilename = trimmedName.isEmpty ? loaded.1 : trimmedName
                        let resolvedName = Self.matchingExtensionFilename(rawFilename, normalizedType: normalized.type)
                        try await append(normalized.data, name: resolvedName, type: normalized.type, total: &total, payload: &payload)
                    } else {
                        try await append(loaded.0, name: hasName ? name : loaded.1, type: type, total: &total, payload: &payload)
                    }
                } catch Failure.tooLarge { throw Failure.tooLarge }
                catch {
                    try Task.checkCancellation()
                    let budget = maxBytes - total
                    guard type.conforms(to: .image), budget > 0,
                          let fallback = await loadImage(provider, maxOutputBytes: budget) else { throw error }
                    try Task.checkCancellation()
                    let stem = Self.sanitizedImageStem(name.isEmpty ? nil : name)
                    let ext = fallback.type.preferredFilenameExtension ?? "png"
                    try await append(fallback.data, name: "\(stem).\(ext)", type: fallback.type, total: &total, payload: &payload)
                }
            } else if provider.canLoadObject(ofClass: UIImage.self) {
                let budget = maxBytes - total
                guard budget > 0 else { throw Failure.tooLarge }
                guard let loaded = await loadImage(provider, maxOutputBytes: budget) else { throw Failure.unsupported }
                let stem = Self.sanitizedImageStem(name.isEmpty ? nil : name)
                let ext = loaded.type.preferredFilenameExtension ?? "png"
                try await append(loaded.data, name: "\(stem).\(ext)", type: loaded.type, total: &total, payload: &payload)
            } else if declaresFileURL || fileURLFailure != nil {
                // Never turn an unreadable file into the text of its local path.
                throw fileURLFailure ?? Failure.unsupported
            } else if provider.canLoadObject(ofClass: NSString.self) {
                let value: String = try await withCheckedThrowingContinuation { continuation in
                    _ = provider.loadObject(ofClass: NSString.self) { object, error in
                        if let string = object as? String { continuation.resume(returning: string) }
                        else { continuation.resume(throwing: error ?? Failure.unsupported) }
                    }
                }
                try appendText(value, to: &payload.text)
            } else if let url = await loadURL(provider), !url.isFileURL {
                try appendText(url.absoluteString, to: &payload.text)
            } else {
                throw Failure.unsupported
            }
            try Task.checkCancellation()
        }
        guard !payload.text.isEmpty || !payload.files.isEmpty else { throw Failure.unavailable }
        return payload
    }

    private static func appendText(_ value: String, to text: inout String) throws {
        let separator = text.isEmpty ? "" : "\n"
        guard value.utf8.count <= maxTextBytes - text.utf8.count - separator.utf8.count else {
            throw Failure.tooLarge
        }
        text.append(separator)
        text.append(value)
    }

    private static func matchingExtensionFilename(_ rawName: String, normalizedType: UTType) -> String {
        let normalized = rawName
            .replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return "" }
        let lastComponent = (normalized as NSString).lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let ext = (lastComponent as NSString).pathExtension
        guard !ext.isEmpty else {
            if lastComponent.hasPrefix(".") {
                let stripped = String(lastComponent.drop(while: { $0 == "." || $0.isWhitespace }))
                if !stripped.isEmpty, !stripped.contains("."),
                   UTType(filenameExtension: stripped)?.conforms(to: .image) == true {
                    return ""
                }
            }
            return lastComponent
        }
        if let existingType = UTType(filenameExtension: ext), existingType == normalizedType {
            let stem = (lastComponent as NSString).deletingPathExtension
                .trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespacesAndNewlines))
            return stem.isEmpty ? "Clipboard." + ext : lastComponent
        }
        if let preferred = normalizedType.preferredFilenameExtension {
            // Preserve extensionless dotted stems (e.g. timestamps) by appending the normalized extension,
            // and rewrite any mismatched image extension (e.g. HEIC -> JPEG or mislabeled PNG -> JPEG).
            let existingIsImage = UTType(filenameExtension: ext)?.conforms(to: .image) == true
            if !existingIsImage {
                return lastComponent + "." + preferred
            }
            return Self.sanitizedImageStem(lastComponent) + "." + preferred
        }
        return lastComponent
    }

    private nonisolated static func encodeUIImageForWebAttachment(_ image: UIImage, maxOutputBytes: Int,
                                                                 maxDimension: Int = 2560) -> (data: Data, type: UTType)? {
        guard maxOutputBytes > 0 else { return nil }
        let hasAlphaForCGImage: (CGImage) -> Bool = { cg in
            let alpha = cg.alphaInfo
            return alpha == .first || alpha == .last ||
                alpha == .premultipliedFirst || alpha == .premultipliedLast || alpha == .alphaOnly
        }
        let encodeCGImage: (CGImage, Bool) -> (data: Data, type: UTType)? = { cg, hasAlpha in
            if hasAlpha, let png = ImagePreviewFile.encodePNG(cg, maxBytes: min(maxOutputBytes, 12 * 1024 * 1024)) {
                return (png, .png)
            }
            guard let jpeg = ImagePreviewFile.encodeJPEG(cg, maxBytes: min(maxOutputBytes, 8 * 1024 * 1024)) else { return nil }
            return (jpeg, .jpeg)
        }
        if let cgImage = image.cgImage,
           image.imageOrientation == .up,
           max(cgImage.width, cgImage.height) <= maxDimension {
            return encodeCGImage(cgImage, hasAlphaForCGImage(cgImage))
        }
        let scale = image.scale > 0 ? image.scale : 1
        let pixelWidth = image.size.width * scale
        let pixelHeight = image.size.height * scale
        if pixelWidth > 0, pixelHeight > 0 {
            let ratio = min(1, CGFloat(maxDimension) / max(pixelWidth, pixelHeight))
            let targetSize = CGSize(
                width: max(1, (pixelWidth * ratio).rounded()),
                height: max(1, (pixelHeight * ratio).rounded())
            )
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let sourceAlpha = image.cgImage.map(hasAlphaForCGImage)
            if let sourceAlpha { format.opaque = !sourceAlpha }
            let rendered = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: targetSize))
            }
            if let renderedCG = rendered.cgImage {
                let hasAlpha = sourceAlpha ?? hasAlphaForCGImage(renderedCG)
                if let encoded = encodeCGImage(renderedCG, hasAlpha) {
                    return encoded
                }
            }
        }
        guard let png = image.pngData() else { return nil }
        if png.count <= maxOutputBytes { return (png, .png) }
        return ImagePreviewFile.normalizeForWebAttachment(png, maxOutputBytes: maxOutputBytes, maxDimension: maxDimension)
    }

    private static func loadImage(_ provider: NSItemProvider, maxOutputBytes: Int) async -> (data: Data, type: UTType)? {
        guard provider.canLoadObject(ofClass: UIImage.self) else { return nil }
        let image: UIImage? = await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: UIImage.self) { object, _ in
                continuation.resume(returning: object as? UIImage)
            }
        }
        guard !Task.isCancelled, let image else { return nil }
        return await Task.detached(priority: .userInitiated) {
            autoreleasepool {
                guard !Task.isCancelled else { return nil }
                return Self.encodeUIImageForWebAttachment(image, maxOutputBytes: maxOutputBytes)
            }
        }.value
    }

    private static func loadURL(_ provider: NSItemProvider) async -> URL? {
        guard provider.canLoadObject(ofClass: NSURL.self) else { return nil }
        return await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: NSURL.self) { object, _ in
                continuation.resume(returning: object as? URL)
            }
        }
    }

    private static func loadFileURL(_ provider: NSItemProvider) async throws -> (Data, URL)? {
        guard provider.canLoadObject(ofClass: NSURL.self) else { return nil }
        return try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadObject(ofClass: NSURL.self) { object, _ in
                guard let url = object as? URL else {
                    // A regular URL may have an alternate string representation.
                    // Only a known unreadable file URL is a hard error.
                    continuation.resume(returning: nil)
                    return
                }
                guard url.isFileURL else { continuation.resume(returning: nil); return }
                do { continuation.resume(returning: (try readCoordinatedFile(url), url)) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    private nonisolated static func readCoordinatedFile(_ url: URL, limit: Int = maxBytes) throws -> Data {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [],
                                                          error: &coordinationError) { readable in
            result = Result { try readFile(readable, limit: limit) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw Failure.unsupported }
        return try result.get()
    }

    private nonisolated static func readFile(_ url: URL, limit: Int = maxBytes) throws -> Data {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize else { throw Failure.unsupported }
        guard size <= limit else { throw Failure.tooLarge }
        let data = try Data(contentsOf: url)
        guard data.count <= limit else { throw Failure.tooLarge }
        return data
    }

    private static func loadFile(_ provider: NSItemProvider, type: UTType, limit: Int = maxBytes) async throws -> (Data, String) {
        try Task.checkCancellation()
        // The provider owns the temporary URL; copy bytes inside its completion.
        do {
            return try await withCheckedThrowingContinuation { continuation in
                _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                    guard let url else { continuation.resume(throwing: error ?? Failure.unsupported); return }
                    do { continuation.resume(returning: (try readFile(url, limit: limit), url.lastPathComponent)) }
                    catch { continuation.resume(throwing: error) }
                }
            }
        } catch Failure.tooLarge {
            throw Failure.tooLarge
        } catch {
            try Task.checkCancellation()
            // Files/iCloud providers may offer an in-place representation only.
            do {
                return try await withCheckedThrowingContinuation { continuation in
                    _ = provider.loadInPlaceFileRepresentation(forTypeIdentifier: type.identifier) { url, _, error in
                        guard let url else { continuation.resume(throwing: error ?? Failure.unsupported); return }
                        do { continuation.resume(returning: (try readCoordinatedFile(url, limit: limit), url.lastPathComponent)) }
                        catch { continuation.resume(throwing: error) }
                    }
                }
            } catch Failure.tooLarge { throw Failure.tooLarge }
            catch {
                try Task.checkCancellation()
                /* Last resort: an in-memory data representation. */
            }
            let data: Data = try await withCheckedThrowingContinuation { continuation in
                _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
                    if let data { continuation.resume(returning: data) }
                    else { continuation.resume(throwing: error ?? Failure.unsupported) }
                }
            }
            try Task.checkCancellation()
            guard data.count <= limit else { throw Failure.tooLarge }
            return (data, "")
        }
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

    private static func sanitizedFilename(_ raw: String, type: UTType) -> String {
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
        if name.isEmpty || name == "/" || name == "." || name == ".." {
            name = "Clipboard"
        }
        if (name as NSString).pathExtension.isEmpty,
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
            let resolvedStem = shortened.isEmpty ? "Clipboard" : shortened
            return resolvedStem + "." + ext
        }
        let shortened = truncateFilenameComponent(name, maxCharacters: maxChars, maxUTF8Bytes: maxBytes)
        return shortened.isEmpty ? "Clipboard" : shortened
    }

    private static func append(_ data: Data, name: String, type: UTType,
                               total: inout Int, payload: inout Payload) async throws {
        guard data.count <= maxBytes - total else { throw Failure.tooLarge }
        total += data.count
        let filename = sanitizedFilename(name, type: type)
        let encoded = await Task.detached(priority: .userInitiated) { data.base64EncodedString() }.value
        payload.files.append(["name": filename, "mime": type.preferredMIMEType ?? "application/octet-stream",
                              "base64": encoded])
    }
}
