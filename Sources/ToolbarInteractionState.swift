import Foundation

/// The authoritative lifecycle for mutually exclusive native toolbar work.
/// Tokens make delayed permission, provider and capture callbacks harmless
/// after their originating interaction has ended.
struct ToolbarInteractionState {
    enum Phase: Equatable {
        case idle
        case cameraPreparing(UUID)
        case cameraPreview(UUID)
        case cameraCapturing(UUID)
        case clipboardPreparing(UUID)
        case clipboardPicking(UUID)
        case photoPicking(UUID)
        case pasting(UUID)
        case screenshotCapturing(UUID)
    }

    private(set) var current: Phase = .idle

    var isIdle: Bool { current == .idle }

    func owns(_ token: UUID) -> Bool {
        switch current {
        case .cameraPreparing(let active), .cameraPreview(let active),
             .cameraCapturing(let active), .clipboardPreparing(let active),
             .clipboardPicking(let active), .photoPicking(let active),
             .pasting(let active), .screenshotCapturing(let active):
            return active == token
        case .idle:
            return false
        }
    }

    mutating func beginCamera(token: UUID) -> Bool {
        guard isIdle else { return false }
        current = .cameraPreparing(token)
        return true
    }

    mutating func markCameraReady(token: UUID) -> Bool {
        guard current == .cameraPreparing(token) else { return false }
        current = .cameraPreview(token)
        return true
    }

    mutating func beginCameraCapture(token: UUID) -> Bool {
        guard current == .cameraPreview(token) else { return false }
        current = .cameraCapturing(token)
        return true
    }

    mutating func transitionCameraCaptureToPaste(cameraToken: UUID, pasteToken: UUID) -> Bool {
        guard current == .cameraCapturing(cameraToken) else { return false }
        current = .pasting(pasteToken)
        return true
    }

    mutating func beginClipboard(token: UUID) -> Bool {
        guard isIdle else { return false }
        current = .clipboardPreparing(token)
        return true
    }

    mutating func markClipboardPickerReady(token: UUID) -> Bool {
        guard current == .clipboardPreparing(token) else { return false }
        current = .clipboardPicking(token)
        return true
    }

    mutating func beginPhotoPicker(token: UUID) -> Bool {
        guard isIdle else { return false }
        current = .photoPicking(token)
        return true
    }

    mutating func transitionPhotoPickerToPaste(pickerToken: UUID, pasteToken: UUID) -> Bool {
        guard current == .photoPicking(pickerToken) else { return false }
        current = .pasting(pasteToken)
        return true
    }

    mutating func beginPaste(token: UUID) -> Bool {
        guard isIdle else { return false }
        current = .pasting(token)
        return true
    }

    mutating func beginScreenshot(token: UUID) -> Bool {
        guard isIdle else { return false }
        current = .screenshotCapturing(token)
        return true
    }

    mutating func finish(token: UUID) {
        guard owns(token) else { return }
        current = .idle
    }
}

/// A bounded, one-shot cache for an unused presentation controller.
/// Never retain a controller after handing it to the actual interaction.
struct PreparedMediaResource<Resource: AnyObject> {
    private var resource: Resource?
    var isPrepared: Bool { resource != nil }

    mutating func store(_ resource: Resource) {
        self.resource = resource
    }

    mutating func take() -> Resource? {
        defer { resource = nil }
        return resource
    }

    mutating func discard() { resource = nil }
}
