import Foundation
import UIKit
import QuickLook

final class NativeImagePreviewController: QLPreviewController, QLPreviewControllerDataSource {
    private let files: [URL]
    private let initialIndex: Int
    private let cleanupFolder: URL?

    convenience init(file: URL) {
        self.init(files: [file], initialIndex: 0, cleanupFolder: file.deletingLastPathComponent())
    }

    init(files: [URL], initialIndex: Int = 0, cleanupFolder: URL? = nil) {
        self.files = files
        self.initialIndex = files.indices.contains(initialIndex) ? initialIndex : 0
        self.cleanupFolder = cleanupFolder
        super.init(nibName: nil, bundle: nil)
        dataSource = self
    }

    required init?(coder: NSCoder) { return nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        if files.indices.contains(initialIndex) {
            currentPreviewItemIndex = initialIndex
        }
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { files.count }

    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
        files[index] as NSURL
    }

    deinit {
        if let cleanupFolder {
            try? FileManager.default.removeItem(at: cleanupFolder)
        }
    }
}
