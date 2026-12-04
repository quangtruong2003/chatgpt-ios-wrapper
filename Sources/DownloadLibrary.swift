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

        var id: URL { url }
        var name: String { url.lastPathComponent }

        var symbolName: String {
            let ext = url.pathExtension.lowercased()
            if ["ipa", "apk", "zip", "rar", "7z", "tar", "gz", "xz", "dmg", "pkg", "deb"].contains(ext) {
                return "archivebox"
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

    private static func truncateFilenameComponent(_ value: String, maxCharacters: Int, maxUTF8Bytes: Int) -> String {
        var result = ""
        var chars = 0
        var bytes = 0
        for ch in value {
            let chBytes = ch.utf8.count
            if chars + 1 > maxCharacters || bytes + chBytes > maxUTF8Bytes { break }
            result.append(ch)
            chars += 1
            bytes += chBytes
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func sanitizedFilename(_ raw: String) -> String {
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
            return "Download"
        }
        let maxChars = 180
        let maxBytes = 200
        guard name.count > maxChars || name.utf8.count > maxBytes else { return name }
        let ext = (name as NSString).pathExtension
        if !ext.isEmpty, ext.count <= 20, ext.utf8.count <= 32 {
            let stem = (name as NSString).deletingPathExtension
            let shortened = truncateFilenameComponent(
                stem,
                maxCharacters: max(1, maxChars - ext.count - 1),
                maxUTF8Bytes: max(1, maxBytes - ext.utf8.count - 1)
            )
            let resolvedStem = shortened.isEmpty ? "Download" : shortened
            return resolvedStem + "." + ext
        }
        let shortened = truncateFilenameComponent(name, maxCharacters: maxChars, maxUTF8Bytes: maxBytes)
        return shortened.isEmpty ? "Download" : shortened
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
