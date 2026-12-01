import Foundation

enum DownloadLibrary {
    struct Entry: Identifiable {
        let url: URL
        let date: Date?
        let size: Int?

        var id: URL { url }
        var name: String { url.lastPathComponent }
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
        return urls.compactMap { url -> Entry? in
            guard let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
            return Entry(url: url, date: values.contentModificationDate, size: values.fileSize)
        }
        .sorted {
            let first = $0.date ?? .distantPast
            let second = $1.date ?? .distantPast
            return first == second ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : first > second
        }
    }

    static func matching(_ query: String, in entries: [Entry]) -> [Entry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? entries : entries.filter {
            $0.name.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}
