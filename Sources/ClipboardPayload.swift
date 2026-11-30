import Foundation
import UIKit
import UniformTypeIdentifiers
import ImageIO

/// Reads only on an explicit paste tap. Never writes back to the system clipboard.
/// Files remain in memory and are delivered as actual File objects, not local paths.
@MainActor
enum ClipboardPayload {
    static let maxBytes = 16 * 1024 * 1024
    static let maxTextBytes = 1_000_000
    enum Failure: Error { case unavailable, tooLarge, unsupported }
    struct Payload {
        var text = ""
        var files: [[String: String]] = []
    }

    // Read concrete pasteboard representations too: Safari/Photos may expose
    // image bytes or UIImage alongside a URL or text alternative.
    static func providersForPasteboard(_ board: UIPasteboard) -> [NSItemProvider] {
        let providers = board.itemProviders
        let items = board.items
        if items.count == 1, let image = concreteImageProvider(items[0], name: providers.first?.suggestedName) {
            return [image]
        }
        if items.count <= 1, providers.count <= 1, board.hasImages,
           let image = board.image {
            return [deferredPNGProvider(image)]
        }
        if items.count == providers.count {
            return zip(items, providers).map { item, provider in
                concreteImageProvider(item, name: provider.suggestedName) ?? provider
            }
        }
        return providers
    }

    private static func imageProvider(_ data: Data, type: UTType, name: String?) -> NSItemProvider {
        let provider = NSItemProvider()
        let stem = name.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent } ?? "Clipboard"
        provider.suggestedName = stem + "." + (type.preferredFilenameExtension ?? "png")
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }

    private static func deferredPNGProvider(_ image: UIImage) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = "Clipboard.png"
        provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { completion in
            DispatchQueue.global(qos: .userInitiated).async {
                let data = autoreleasepool { image.pngData() }
                completion(data, data == nil ? Failure.unsupported : nil)
            }
            return nil
        }
        return provider
    }

    private static func concreteImageProvider(_ item: [String: Any], name: String?) -> NSItemProvider? {
        for key in item.keys.sorted() {
            guard let type = UTType(key), type.conforms(to: .image) else { continue }
            if let data = item[key] as? Data, !data.isEmpty,
               let source = CGImageSourceCreateWithData(data as CFData, nil),
               let identifier = CGImageSourceGetType(source),
               let actual = UTType(identifier as String), actual.conforms(to: .image) {
                return imageProvider(data, type: actual, name: name)
            }
            if let image = item[key] as? UIImage {
                return deferredPNGProvider(image)
            }
        }
        // Some producers supply a data URL as the alternate string representation.
        // Do not fetch arbitrary external URLs or convert ordinary copied links.
        for value in item.values {
            guard let string = value as? String, string.hasPrefix("data:image/"),
                  let comma = string.firstIndex(of: ","),
                  string[..<comma].hasSuffix(";base64"),
                  string.utf8.count <= 22_369_624,
                  let data = Data(base64Encoded: String(string[string.index(after: comma)...])),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let identifier = CGImageSourceGetType(source),
                  let actual = UTType(identifier as String), actual.conforms(to: .image) else { continue }
            return imageProvider(data, type: actual, name: nil)
        }
        return nil
    }

    static func read(_ providers: [NSItemProvider]) async throws -> Payload {
        guard !providers.isEmpty else { throw Failure.unavailable }
        guard providers.count <= 12 else { throw Failure.tooLarge }
        var payload = Payload()
        var total = 0
        for provider in providers {
            let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
            let name = provider.suggestedName ?? ""
            let hasName = !URL(fileURLWithPath: name).pathExtension.isEmpty && !name.isEmpty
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
                catch { fileURLFailure = error }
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
                    let loaded = try await loadFile(provider, type: type)
                    if type.conforms(to: .image) {
                        guard let source = CGImageSourceCreateWithData(loaded.0 as CFData, nil),
                              let identifier = CGImageSourceGetType(source),
                              let actual = UTType(identifier as String), actual.conforms(to: .image) else { throw Failure.unsupported }
                        try await append(loaded.0, name: hasName ? name : loaded.1, type: actual, total: &total, payload: &payload)
                    } else {
                        try await append(loaded.0, name: hasName ? name : loaded.1, type: type, total: &total, payload: &payload)
                    }
                } catch Failure.tooLarge { throw Failure.tooLarge }
                catch {
                    guard type.conforms(to: .image), let png = await loadImage(provider) else { throw error }
                    try await append(png, name: "Clipboard.png", type: .png, total: &total, payload: &payload)
                }
            } else if provider.canLoadObject(ofClass: UIImage.self) {
                guard let png = await loadImage(provider) else { throw Failure.unsupported }
                try await append(png, name: "Clipboard.png", type: .png, total: &total, payload: &payload)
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
                payload.text += (payload.text.isEmpty ? "" : "\n") + value
            } else if let url = await loadURL(provider), !url.isFileURL {
                payload.text += (payload.text.isEmpty ? "" : "\n") + url.absoluteString
            } else {
                throw Failure.unsupported
            }
            guard payload.text.utf8.count <= maxTextBytes else { throw Failure.tooLarge }
        }
        guard !payload.text.isEmpty || !payload.files.isEmpty else { throw Failure.unavailable }
        return payload
    }

    private static func loadImage(_ provider: NSItemProvider) async -> Data? {
        guard provider.canLoadObject(ofClass: UIImage.self) else { return nil }
        let image: UIImage? = await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: UIImage.self) { object, _ in
                continuation.resume(returning: object as? UIImage)
            }
        }
        guard let image else { return nil }
        return await Task.detached(priority: .userInitiated) {
            autoreleasepool { image.pngData() }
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

    private nonisolated static func readCoordinatedFile(_ url: URL) throws -> Data {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [],
                                                          error: &coordinationError) { readable in
            result = Result { try readFile(readable) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw Failure.unsupported }
        return try result.get()
    }

    private nonisolated static func readFile(_ url: URL) throws -> Data {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize else { throw Failure.unsupported }
        guard size <= 16 * 1024 * 1024 else { throw Failure.tooLarge }
        let data = try Data(contentsOf: url)
        guard data.count <= 16 * 1024 * 1024 else { throw Failure.tooLarge }
        return data
    }

    private static func loadFile(_ provider: NSItemProvider, type: UTType) async throws -> (Data, String) {
        // The provider owns the temporary URL; copy bytes inside its completion.
        do {
            return try await withCheckedThrowingContinuation { continuation in
                _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                    guard let url else { continuation.resume(throwing: error ?? Failure.unsupported); return }
                    do { continuation.resume(returning: (try readFile(url), url.lastPathComponent)) }
                    catch { continuation.resume(throwing: error) }
                }
            }
        } catch Failure.tooLarge {
            throw Failure.tooLarge
        } catch {
            // Files/iCloud providers may offer an in-place representation only.
            do {
                return try await withCheckedThrowingContinuation { continuation in
                    _ = provider.loadInPlaceFileRepresentation(forTypeIdentifier: type.identifier) { url, _, error in
                        guard let url else { continuation.resume(throwing: error ?? Failure.unsupported); return }
                        do { continuation.resume(returning: (try readCoordinatedFile(url), url.lastPathComponent)) }
                        catch { continuation.resume(throwing: error) }
                    }
                }
            } catch Failure.tooLarge { throw Failure.tooLarge }
            catch { /* Last resort: an in-memory data representation. */ }
            let data: Data = try await withCheckedThrowingContinuation { continuation in
                _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
                    if let data { continuation.resume(returning: data) }
                    else { continuation.resume(throwing: error ?? Failure.unsupported) }
                }
            }
            guard data.count <= maxBytes else { throw Failure.tooLarge }
            return (data, "")
        }
    }

    private static func append(_ data: Data, name: String, type: UTType,
                               total: inout Int, payload: inout Payload) async throws {
        guard data.count <= maxBytes - total else { throw Failure.tooLarge }
        total += data.count
        var filename = URL(fileURLWithPath: name.isEmpty ? "Clipboard" : name).lastPathComponent
        if filename.isEmpty || filename == "/" || filename == "." || filename == ".." { filename = "Clipboard" }
        if URL(fileURLWithPath: filename).pathExtension.isEmpty,
           let ext = type.preferredFilenameExtension { filename += "." + ext }
        let encoded = await Task.detached(priority: .userInitiated) { data.base64EncodedString() }.value
        payload.files.append(["name": filename, "mime": type.preferredMIMEType ?? "application/octet-stream",
                              "base64": encoded])
    }
}
