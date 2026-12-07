import Foundation
import UniformTypeIdentifiers

enum DownloadLibrary {
    enum SortOrder: String, CaseIterable, Equatable {
        case newest
        case name
        case largest
    }

    struct Entry: Identifiable, Equatable {
        let url: URL
        let date: Date?
        let size: Int?
        let symbolName: String

        var id: URL { url }
        var name: String { url.lastPathComponent }

        init(url: URL, date: Date?, size: Int?) {
            self.url = url
            self.date = date
            self.size = size
            self.symbolName = DownloadLibrary.symbolName(for: url)
        }

        static func == (lhs: Entry, rhs: Entry) -> Bool {
            lhs.url == rhs.url && lhs.date == rhs.date && lhs.size == rhs.size
        }
    }

    private static func symbolName(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        if ["ipa", "apk", "zip", "rar", "7z", "tar", "gz", "xz", "dmg", "pkg", "deb"].contains(ext) {
            return "archivebox"
        }
        if ext == "md" || ext == "markdown" {
            return "doc.text"
        }
        guard let type = UTType(filenameExtension: ext) else { return "doc" }
        if type.conforms(to: .image) { return "photo" }
        if type.conforms(to: .pdf) { return "doc.richtext" }
        if type.conforms(to: .spreadsheet) || ext == "csv" || ext == "tsv" { return "tablecells" }
        if type.conforms(to: .audio) { return "waveform" }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return "film" }
        if type.conforms(to: .sourceCode) || type.conforms(to: .json) || type.conforms(to: .plainText) {
            return "doc.text"
        }
        return "doc"
    }

    static func entries(in folder: URL) throws -> [Entry] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey]
        let urls: [URL]
        do {
            urls = try FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
            )
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
        let items: [Entry] = urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
            return Entry(url: url, date: values.contentModificationDate, size: values.fileSize)
        }
        return sorted(items, by: .newest)
    }

    static func sorted(_ entries: [Entry], by order: SortOrder) -> [Entry] {
        entries.sorted { lhs, rhs in
            switch order {
            case .newest:
                let first = lhs.date ?? .distantPast
                let second = rhs.date ?? .distantPast
                return first == second ? lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending : first > second
            case .name:
                let comparison = lhs.name.localizedStandardCompare(rhs.name)
                if comparison != .orderedSame { return comparison == .orderedAscending }
                return (lhs.date ?? .distantPast) > (rhs.date ?? .distantPast)
            case .largest:
                let first = lhs.size ?? -1
                let second = rhs.size ?? -1
                if first != second { return first > second }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
    }

    static func totalBytes(of entries: [Entry]) -> Int64 {
        entries.reduce(0) { $0 + Int64(max(0, $1.size ?? 0)) }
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

    private static func sanitizedPathComponent(_ raw: String, stripMarkdownExtension: Bool = false) -> String {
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
        if stripMarkdownExtension && name.lowercased().hasSuffix(".md") {
            name = String(name.dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        while let first = name.first, first == "." || first.isWhitespace {
            name.removeFirst()
        }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name == "/" || name == "." || name == ".." {
            return ""
        }
        return name
    }

    static func sanitizedFilename(_ raw: String) -> String {
        let name = sanitizedPathComponent(raw)
        if name.isEmpty {
            return "Download"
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
            let resolvedStem = shortened.isEmpty ? "Download" : shortened
            return resolvedStem + "." + ext
        }
        let shortened = truncateFilenameComponent(name, maxCharacters: maxChars, maxUTF8Bytes: maxBytes)
        return shortened.isEmpty ? "Download" : shortened
    }

    static func sanitizedMarkdownFilename(title: String, fallback: String = "ChatGPT Conversation") -> String {
        let rawStem = sanitizedPathComponent(title, stripMarkdownExtension: true)
        let fallbackStem = sanitizedPathComponent(fallback, stripMarkdownExtension: true)
        let resolvedFallback = fallbackStem.isEmpty ? "ChatGPT Conversation" : fallbackStem
        let stem = rawStem.isEmpty ? resolvedFallback : rawStem
        let shortened = truncateFilenameComponent(stem, maxCharacters: 177, maxUTF8Bytes: 197)
        let finalStem = shortened.isEmpty ? truncateFilenameComponent(resolvedFallback, maxCharacters: 177, maxUTF8Bytes: 197) : shortened
        return (finalStem.isEmpty ? "ChatGPT Conversation" : finalStem) + ".md"
    }

    static func uniqueFileURL(in folder: URL, filename: String, fileManager: FileManager = .default) -> URL {
        let maxBytes = 235
        let sanitized = sanitizedPathComponent(filename)
        let safeInput = sanitized.isEmpty ? "Download" : sanitized
        let nsName = safeInput as NSString
        let rawExt = nsName.pathExtension
        let rawStem = rawExt.isEmpty ? safeInput : nsName.deletingPathExtension
        let ext = utf8FilesystemByteCount(rawExt) <= 32 ? rawExt : ""
        let stem = ext.isEmpty ? safeInput : (rawStem.isEmpty ? "Download" : rawStem)
        let extSuffix = ext.isEmpty ? "" : ".\(ext)"
        let extBytes = utf8FilesystemByteCount(extSuffix)

        let initialName: String
        if utf8FilesystemByteCount(safeInput) <= maxBytes {
            initialName = safeInput
        } else {
            let budget = max(1, maxBytes - extBytes)
            let truncated = truncateFilenameComponent(stem, maxCharacters: Int.max, maxUTF8Bytes: budget)
            initialName = (truncated.isEmpty ? "Download" : truncated) + extSuffix
        }

        var destination = folder.appendingPathComponent(initialName)
        var index = 2
        while fileManager.fileExists(atPath: destination.path) {
            let suffix = " (\(index))"
            let suffixBytes = utf8FilesystemByteCount(suffix)
            let stemBudget = max(1, maxBytes - suffixBytes - extBytes)
            let truncatedStem: String
            if utf8FilesystemByteCount(stem) <= stemBudget {
                truncatedStem = stem
            } else {
                let shortened = truncateFilenameComponent(stem, maxCharacters: Int.max, maxUTF8Bytes: stemBudget)
                truncatedStem = shortened.isEmpty ? "Download" : shortened
            }
            destination = folder.appendingPathComponent(truncatedStem + suffix + extSuffix)
            index += 1
        }
        return destination
    }

    static func canAttachToChat(_ entry: Entry, maxBytes: Int = 16 * 1024 * 1024,
                                maxImageSourceBytes: Int = 64 * 1024 * 1024) -> Bool {
        if let size = entry.size, size <= 0 { return false }
        let declaredType = UTType(filenameExtension: entry.url.pathExtension)
        let isRasterImage = declaredType?.conforms(to: .image) == true && declaredType?.conforms(to: .svg) != true
        let limit = isRasterImage ? maxImageSourceBytes : maxBytes
        if let size = entry.size {
            return size <= limit
        }
        return true
    }

    static func matching(_ query: String, in entries: [Entry]) -> [Entry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? entries : entries.filter {
            $0.name.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}
