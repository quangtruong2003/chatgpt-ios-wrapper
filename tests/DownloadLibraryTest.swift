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
        precondition(DownloadLibrary.Entry(url: folder.appendingPathComponent("Chat.md"), date: nil, size: 10).symbolName == "doc.text")
        precondition(DownloadLibrary.Entry(url: folder.appendingPathComponent("Notes.MD"), date: nil, size: 10).symbolName == "doc.text")
        precondition(DownloadLibrary.Entry(url: folder.appendingPathComponent("Guide.markdown"), date: nil, size: 10).symbolName == "doc.text")
        precondition(DownloadLibrary.Entry(url: folder.appendingPathComponent("Audio.wav"), date: nil, size: 10).symbolName == "waveform")
        precondition(DownloadLibrary.Entry(url: folder.appendingPathComponent("Clip.mp4"), date: nil, size: 10).symbolName == "film")
        precondition(DownloadLibrary.Entry(url: folder.appendingPathComponent("Unknown.xyzbin"), date: nil, size: 10).symbolName == "doc")
        let eqDate = Date(timeIntervalSince1970: 500)
        let eqEntryA = DownloadLibrary.Entry(url: report, date: eqDate, size: 42)
        let eqEntryB = DownloadLibrary.Entry(url: report, date: eqDate, size: 42)
        let eqDiffDate = DownloadLibrary.Entry(url: report, date: Date(timeIntervalSince1970: 501), size: 42)
        let eqDiffSize = DownloadLibrary.Entry(url: report, date: eqDate, size: 43)
        precondition(eqEntryA == eqEntryB)
        precondition(eqEntryA != eqDiffDate)
        precondition(eqEntryA != eqDiffSize)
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
        precondition(shortenedVN.utf8.count <= 200 && shortenedVN.decomposedStringWithCanonicalMapping.utf8.count <= 200 && shortenedVN.hasSuffix(".pdf") && !shortenedVN.hasPrefix("."))
        // 55 NFC "ệ" characters fit under 180 chars / 200 NFC bytes, yet expand to >255 NFD bytes on APFS.
        let nfcBorderlineVN = String(repeating: "ệ", count: 55) + ".pdf"
        let shortenedBorderlineVN = DownloadLibrary.sanitizedFilename(nfcBorderlineVN)
        precondition(shortenedBorderlineVN.decomposedStringWithCanonicalMapping.utf8.count <= 200 && shortenedBorderlineVN.hasSuffix(".pdf"))
        let preDecomposedVN = (String(repeating: "ệ", count: 55) + ".pdf").decomposedStringWithCanonicalMapping
        let shortenedNFD = DownloadLibrary.sanitizedFilename(preDecomposedVN)
        precondition(shortenedNFD.decomposedStringWithCanonicalMapping.utf8.count <= 200 && shortenedNFD.hasSuffix(".pdf"))

        // Markdown export filename sanitization: dot/slash/empty fallbacks, .md stripping, and NFD byte bounds.
        precondition(DownloadLibrary.sanitizedMarkdownFilename(title: "") == "ChatGPT Conversation.md")
        precondition(DownloadLibrary.sanitizedMarkdownFilename(title: "   ") == "ChatGPT Conversation.md")
        precondition(DownloadLibrary.sanitizedMarkdownFilename(title: ".") == "ChatGPT Conversation.md")
        precondition(DownloadLibrary.sanitizedMarkdownFilename(title: "..") == "ChatGPT Conversation.md")
        precondition(DownloadLibrary.sanitizedMarkdownFilename(title: "...") == "ChatGPT Conversation.md")
        precondition(DownloadLibrary.sanitizedMarkdownFilename(title: "/") == "ChatGPT Conversation.md")
        precondition(DownloadLibrary.sanitizedMarkdownFilename(title: ".md") == "ChatGPT Conversation.md")
        precondition(DownloadLibrary.sanitizedMarkdownFilename(title: "Notes.md") == "Notes.md")
        precondition(DownloadLibrary.sanitizedMarkdownFilename(title: "../Sprint Plan.MD") == "Sprint Plan.md")
        precondition(DownloadLibrary.sanitizedMarkdownFilename(title: "..", fallback: "Cuộc trò chuyện") == "Cuộc trò chuyện.md")
        let longMarkdownVN = DownloadLibrary.sanitizedMarkdownFilename(title: String(repeating: "ệ", count: 65))
        precondition(longMarkdownVN.hasSuffix(".md") && !longMarkdownVN.hasPrefix("."))
        precondition(longMarkdownVN.decomposedStringWithCanonicalMapping.utf8.count <= 200)

        // Unique file URL collision suffixing and APFS <=235 NFD byte-budget enforcement.
        let uniqueBase = DownloadLibrary.uniqueFileURL(in: folder, filename: "Export.md", fileManager: manager)
        precondition(uniqueBase.lastPathComponent == "Export.md")
        try Data("one".utf8).write(to: uniqueBase)
        let uniqueSecond = DownloadLibrary.uniqueFileURL(in: folder, filename: "Export.md", fileManager: manager)
        precondition(uniqueSecond.lastPathComponent == "Export (2).md")
        try Data("two".utf8).write(to: uniqueSecond)
        let uniqueThird = DownloadLibrary.uniqueFileURL(in: folder, filename: "Export.md", fileManager: manager)
        precondition(uniqueThird.lastPathComponent == "Export (3).md")

        let longUniqueInput = String(repeating: "ệ", count: 60) + ".md"
        let longUniqueFirst = DownloadLibrary.uniqueFileURL(in: folder, filename: longUniqueInput, fileManager: manager)
        precondition(longUniqueFirst.lastPathComponent.hasSuffix(".md"))
        precondition(longUniqueFirst.lastPathComponent.decomposedStringWithCanonicalMapping.utf8.count <= 235)
        try Data("first".utf8).write(to: longUniqueFirst)
        let longUniqueSecond = DownloadLibrary.uniqueFileURL(in: folder, filename: longUniqueInput, fileManager: manager)
        precondition(longUniqueSecond.lastPathComponent != longUniqueFirst.lastPathComponent)
        precondition(longUniqueSecond.lastPathComponent.hasSuffix(" (2).md"))
        precondition(longUniqueSecond.lastPathComponent.decomposedStringWithCanonicalMapping.utf8.count <= 235)

        // Trust-boundary sanitization inside uniqueFileURL blocks traversal, slashes, dotfiles, and control chars.
        let unsafeUniqueCases: [(String, String)] = [
            ("../../escape.txt", "escape.txt"),
            ("C:\\Users\\demo\\win.txt", "win.txt"),
            ("sub/dir/nested.md", "nested.md"),
            ("..", "Download"),
            (".", "Download"),
            ("/", "Download"),
            ("   ", "Download"),
            (".env", "env"),
            ("...hidden.txt", "hidden.txt"),
            (".\0report.txt", "report.txt")
        ]
        for (rawInput, expectedName) in unsafeUniqueCases {
            let safeURL = DownloadLibrary.uniqueFileURL(in: folder, filename: rawInput, fileManager: manager)
            precondition(safeURL.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL,
                         "uniqueFileURL must keep \(rawInput) inside target folder")
            precondition(safeURL.lastPathComponent == expectedName,
                         "Expected \(expectedName) for \(rawInput), got \(safeURL.lastPathComponent)")
            precondition(!safeURL.lastPathComponent.hasPrefix(".") && !safeURL.lastPathComponent.contains("/"))
        }

        // Attachability checks enforce non-empty size and raster-image vs general/SVG byte limits.
        precondition(DownloadLibrary.canAttachToChat(files[0]))
        precondition(!DownloadLibrary.canAttachToChat(DownloadLibrary.Entry(url: report, date: nil, size: 0)))
        precondition(!DownloadLibrary.canAttachToChat(DownloadLibrary.Entry(url: archive, date: nil, size: 17 * 1024 * 1024)))
        precondition(DownloadLibrary.canAttachToChat(DownloadLibrary.Entry(url: folder.appendingPathComponent("Huge.heic"), date: nil, size: 30 * 1024 * 1024)))
        precondition(!DownloadLibrary.canAttachToChat(DownloadLibrary.Entry(url: folder.appendingPathComponent("TooHuge.heic"), date: nil, size: 70 * 1024 * 1024)))
        precondition(DownloadLibrary.canAttachToChat(DownloadLibrary.Entry(url: folder.appendingPathComponent("Vector.svg"), date: nil, size: 1024)))
        precondition(!DownloadLibrary.canAttachToChat(DownloadLibrary.Entry(url: folder.appendingPathComponent("HugeVector.svg"), date: nil, size: 20 * 1024 * 1024)))

        // Precomputed metadata & custom-limit attachability edge cases.
        let defaultMaxBytes = 16 * 1024 * 1024
        let defaultMaxImageBytes = 64 * 1024 * 1024

        let rasterPng = DownloadLibrary.Entry(url: folder.appendingPathComponent("Photo.png"), date: nil, size: 10)
        let rasterJpg = DownloadLibrary.Entry(url: folder.appendingPathComponent("Pic.JPEG"), date: nil, size: defaultMaxImageBytes)
        let rasterOver = DownloadLibrary.Entry(url: folder.appendingPathComponent("Over.heic"), date: nil, size: defaultMaxImageBytes + 1)
        let svgEntry = DownloadLibrary.Entry(url: folder.appendingPathComponent("Diagram.svg"), date: nil, size: defaultMaxBytes)
        let svgOver = DownloadLibrary.Entry(url: folder.appendingPathComponent("DiagramOver.svg"), date: nil, size: defaultMaxBytes + 1)
        let docBoundary = DownloadLibrary.Entry(url: folder.appendingPathComponent("Spec.pdf"), date: nil, size: defaultMaxBytes)
        let docOver = DownloadLibrary.Entry(url: folder.appendingPathComponent("SpecOver.pdf"), date: nil, size: defaultMaxBytes + 1)
        let noExtEntry = DownloadLibrary.Entry(url: folder.appendingPathComponent("README"), date: nil, size: nil)
        let zeroEntry = DownloadLibrary.Entry(url: folder.appendingPathComponent("Empty.png"), date: nil, size: 0)
        let negativeEntry = DownloadLibrary.Entry(url: folder.appendingPathComponent("Invalid.txt"), date: nil, size: -1)

        precondition(files[0].name == "Báo cáo.txt")
        precondition(files[0].fileExtensionTag == "TXT")
        precondition(files[1].fileExtensionTag == "IPA")
        precondition(rasterPng.fileExtensionTag == "PNG")
        precondition(rasterJpg.fileExtensionTag == "JPEG")
        precondition(noExtEntry.fileExtensionTag == nil)
        precondition(DownloadLibrary.Entry(url: folder.appendingPathComponent("Doc.tarbz2"), date: nil, size: 10).fileExtensionTag == "TARBZ2")
        precondition(DownloadLibrary.Entry(url: folder.appendingPathComponent("Guide.markdown"), date: nil, size: 10).fileExtensionTag == nil)
        precondition(DownloadLibrary.Entry(url: folder.appendingPathComponent("Long.1234567"), date: nil, size: 10).fileExtensionTag == nil)
        precondition(DownloadLibrary.Entry(url: folder.appendingPathComponent("TrailingDot."), date: nil, size: 10).fileExtensionTag == nil)
        precondition(DownloadLibrary.Entry(url: folder.appendingPathComponent("WhitespaceExt.   "), date: nil, size: 10).fileExtensionTag == nil)
        precondition(DownloadLibrary.Entry(url: folder.appendingPathComponent("PaddedExt. pdf "), date: nil, size: 10).fileExtensionTag == "PDF")
        precondition(rasterPng.isRasterImage && rasterJpg.isRasterImage && rasterOver.isRasterImage)
        precondition(!svgEntry.isRasterImage && !docBoundary.isRasterImage && !noExtEntry.isRasterImage)
        precondition(!DownloadLibrary.Entry(url: archive, date: nil, size: 10).isRasterImage)
        precondition(!DownloadLibrary.Entry(url: folder.appendingPathComponent("Chat.md"), date: nil, size: 10).isRasterImage)

        precondition(rasterPng.isAttachableAtDefaultLimits && DownloadLibrary.canAttachToChat(rasterPng))
        precondition(rasterJpg.isAttachableAtDefaultLimits && DownloadLibrary.canAttachToChat(rasterJpg))
        precondition(!rasterOver.isAttachableAtDefaultLimits && !DownloadLibrary.canAttachToChat(rasterOver))
        precondition(svgEntry.isAttachableAtDefaultLimits && DownloadLibrary.canAttachToChat(svgEntry))
        precondition(!svgOver.isAttachableAtDefaultLimits && !DownloadLibrary.canAttachToChat(svgOver))
        precondition(docBoundary.isAttachableAtDefaultLimits && DownloadLibrary.canAttachToChat(docBoundary))
        precondition(!docOver.isAttachableAtDefaultLimits && !DownloadLibrary.canAttachToChat(docOver))
        precondition(noExtEntry.isAttachableAtDefaultLimits && DownloadLibrary.canAttachToChat(noExtEntry))
        precondition(!zeroEntry.isAttachableAtDefaultLimits && !DownloadLibrary.canAttachToChat(zeroEntry))
        precondition(!negativeEntry.isAttachableAtDefaultLimits && !DownloadLibrary.canAttachToChat(negativeEntry))

        // Custom limits bypass default fast-path and still respect raster vs non-raster/SVG and zero/nil rules.
        precondition(!DownloadLibrary.canAttachToChat(rasterPng, maxBytes: 5, maxImageSourceBytes: 5))
        precondition(DownloadLibrary.canAttachToChat(rasterPng, maxBytes: 5, maxImageSourceBytes: 10))
        precondition(DownloadLibrary.canAttachToChat(rasterOver, maxBytes: 1024, maxImageSourceBytes: defaultMaxImageBytes + 1))
        precondition(!DownloadLibrary.canAttachToChat(docBoundary, maxBytes: defaultMaxBytes - 1))
        precondition(DownloadLibrary.canAttachToChat(docOver, maxBytes: defaultMaxBytes + 1))
        precondition(!DownloadLibrary.canAttachToChat(svgEntry, maxBytes: defaultMaxBytes - 1, maxImageSourceBytes: defaultMaxImageBytes))
        precondition(DownloadLibrary.canAttachToChat(svgOver, maxBytes: defaultMaxBytes + 1, maxImageSourceBytes: 1024))
        precondition(DownloadLibrary.canAttachToChat(noExtEntry, maxBytes: 1, maxImageSourceBytes: 1))
        precondition(!DownloadLibrary.canAttachToChat(zeroEntry, maxBytes: defaultMaxBytes * 10, maxImageSourceBytes: defaultMaxImageBytes * 10))
        print("Download listing, metadata, sorting, safe file filtering and filename search: PASS")
    }
}
