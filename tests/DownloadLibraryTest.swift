import Foundation

@main
struct DownloadLibraryTest {
    static func main() throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? manager.removeItem(at: folder) }
        let empty = try DownloadLibrary.entries(in: folder)
        precondition(empty.isEmpty)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)

        let report = folder.appendingPathComponent("Báo cáo.txt")
        let archive = folder.appendingPathComponent("Archive.ipa")
        try Data([1, 2]).write(to: report)
        try Data([3]).write(to: archive)
        try Data([4]).write(to: folder.appendingPathComponent(".partial"))
        try manager.createDirectory(at: folder.appendingPathComponent("Folder"), withIntermediateDirectories: false)
        try manager.createSymbolicLink(at: folder.appendingPathComponent("Link"), withDestinationURL: report)
        try manager.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: archive.path)
        try manager.setAttributes([.modificationDate: Date(timeIntervalSince1970: 200)], ofItemAtPath: report.path)

        let files = try DownloadLibrary.entries(in: folder)
        precondition(files.map(\.name) == ["Báo cáo.txt", "Archive.ipa"])
        precondition(files.map(\.size) == [2, 1])
        precondition(files.map(\.symbolName) == ["doc.text", "archivebox"])
        precondition(DownloadLibrary.Entry(url: folder.appendingPathComponent("Spec.pdf"), date: nil, size: 10).symbolName == "doc.richtext")
        precondition(DownloadLibrary.Entry(url: folder.appendingPathComponent("Photo.png"), date: nil, size: 10).symbolName == "photo")
        precondition(DownloadLibrary.Entry(url: folder.appendingPathComponent("Table.csv"), date: nil, size: 10).symbolName == "tablecells")
        precondition(files[0] == files[0] && files[0] != files[1])
        precondition(DownloadLibrary.matching("  BAO CAO ", in: files).map(\.name) == ["Báo cáo.txt"],
                     "Search matches the accented filename regardless of its on-disk Unicode representation")
        precondition(DownloadLibrary.matching("ipa", in: files).map(\.name) == ["Archive.ipa"])
        precondition(DownloadLibrary.matching("   ", in: files).count == 2)
        precondition(DownloadLibrary.matching("missing", in: files).isEmpty)
        precondition(DownloadLibrary.sorted(files, by: .name).map(\.name) == ["Archive.ipa", "Báo cáo.txt"])
        precondition(DownloadLibrary.sorted(files, by: .largest).map(\.name) == ["Báo cáo.txt", "Archive.ipa"])
        precondition(DownloadLibrary.sorted(files, by: .newest).map(\.name) == ["Báo cáo.txt", "Archive.ipa"])
        let tied = [
            DownloadLibrary.Entry(url: folder.appendingPathComponent("zeta.bin"), date: nil, size: 10),
            DownloadLibrary.Entry(url: folder.appendingPathComponent("alpha.bin"), date: nil, size: 10),
            DownloadLibrary.Entry(url: folder.appendingPathComponent("huge.bin"), date: nil, size: 500)
        ]
        precondition(DownloadLibrary.sorted(tied, by: .largest).map(\.name) == ["huge.bin", "alpha.bin", "zeta.bin"])
        precondition(DownloadLibrary.totalBytes(of: files) == 3)
        precondition(DownloadLibrary.totalBytes(of: [DownloadLibrary.Entry(url: report, date: nil, size: nil)]) == 0)

        // Filename sanitization prevents path traversal, root slash, hidden dotfiles, control chars, and APFS >255-byte names.
        precondition(DownloadLibrary.sanitizedFilename("../../report.pdf") == "report.pdf")
        precondition(DownloadLibrary.sanitizedFilename("C:\\Users\\demo\\report.pdf") == "report.pdf")
        precondition(DownloadLibrary.sanitizedFilename("/") == "Download")
        precondition(DownloadLibrary.sanitizedFilename("..") == "Download")
        precondition(DownloadLibrary.sanitizedFilename(". .") == "Download")
        precondition(DownloadLibrary.sanitizedFilename("   ") == "Download")
        precondition(DownloadLibrary.sanitizedFilename(".env") == "env")
        precondition(DownloadLibrary.sanitizedFilename("...hidden.txt") == "hidden.txt")
        precondition(DownloadLibrary.sanitizedFilename(". .hidden.txt") == "hidden.txt")
        precondition(DownloadLibrary.sanitizedFilename(".\0report.txt") == "report.txt")
        let longName = String(repeating: "a", count: 220) + ".pdf"
        let shortened = DownloadLibrary.sanitizedFilename(longName)
        precondition(shortened.count <= 180 && shortened.utf8.count <= 200 && shortened.hasSuffix(".pdf"))
        let longVietnamese = String(repeating: "ệ", count: 120) + ".pdf"
        let shortenedVN = DownloadLibrary.sanitizedFilename(longVietnamese)
        precondition(shortenedVN.utf8.count <= 200 && shortenedVN.hasSuffix(".pdf") && !shortenedVN.hasPrefix("."))

        // Attachability checks enforce non-empty size and raster-image vs general/SVG byte limits.
        precondition(DownloadLibrary.canAttachToChat(files[0]))
        precondition(!DownloadLibrary.canAttachToChat(DownloadLibrary.Entry(url: report, date: nil, size: 0)))
        precondition(!DownloadLibrary.canAttachToChat(DownloadLibrary.Entry(url: archive, date: nil, size: 17 * 1024 * 1024)))
        precondition(DownloadLibrary.canAttachToChat(DownloadLibrary.Entry(url: folder.appendingPathComponent("Huge.heic"), date: nil, size: 30 * 1024 * 1024)))
        precondition(!DownloadLibrary.canAttachToChat(DownloadLibrary.Entry(url: folder.appendingPathComponent("TooHuge.heic"), date: nil, size: 70 * 1024 * 1024)))
        precondition(DownloadLibrary.canAttachToChat(DownloadLibrary.Entry(url: folder.appendingPathComponent("Vector.svg"), date: nil, size: 1024)))
        precondition(!DownloadLibrary.canAttachToChat(DownloadLibrary.Entry(url: folder.appendingPathComponent("HugeVector.svg"), date: nil, size: 20 * 1024 * 1024)))
        print("Download listing, metadata, sorting, safe file filtering and filename search: PASS")
    }
}
