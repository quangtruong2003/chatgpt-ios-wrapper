import Foundation
import ImageIO

@main
struct ImagePreviewFileTest {
    static func main() throws {
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aS1sAAAAASUVORK5CYII="
        let file = try ImagePreviewFile.create(base64: png)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        precondition(file.pathExtension == "png")
        let data = try Data(contentsOf: file)
        precondition(data == Data(base64Encoded: png))
        precondition(CGImageSourceCreateWithURL(file as CFURL, nil) != nil)
        for invalid in ["", "not-base64!", Data("not an image".utf8).base64EncodedString()] {
            do {
                let unexpected = try ImagePreviewFile.create(base64: invalid)
                try? FileManager.default.removeItem(at: unexpected.deletingLastPathComponent())
                fatalError("Invalid input was accepted")
            } catch ImagePreviewFile.Failure.invalidImage {
                // Expected rejection.
            }
        }
        print("Native ImageIO validation, byte preservation and invalid-input rejection: PASS")
    }
}
