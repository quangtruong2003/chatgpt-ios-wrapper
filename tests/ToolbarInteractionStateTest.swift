import Foundation

@main
struct ToolbarInteractionStateTest {
    static func main() {
        var state = ToolbarInteractionState()
        precondition(state.isIdle)

        let camera = UUID()
        precondition(state.beginCamera(token: camera))
        precondition(state.current == .cameraPreparing(camera))
        precondition(!state.beginClipboard(token: UUID()))
        precondition(!state.beginPaste(token: UUID()))
        precondition(!state.markCameraReady(token: UUID()))
        precondition(state.markCameraReady(token: camera))
        precondition(state.current == .cameraPreview(camera))
        precondition(!state.transitionCameraCaptureToPaste(cameraToken: camera, pasteToken: UUID()))
        precondition(state.beginCameraCapture(token: camera))
        precondition(state.current == .cameraCapturing(camera))
        let handedOffPaste = UUID()
        precondition(!state.transitionCameraCaptureToPaste(cameraToken: UUID(), pasteToken: handedOffPaste))
        precondition(state.transitionCameraCaptureToPaste(cameraToken: camera, pasteToken: handedOffPaste))
        precondition(state.current == .pasting(handedOffPaste))
        state.finish(token: camera)
        precondition(!state.isIdle)
        state.finish(token: handedOffPaste)
        precondition(state.isIdle)

        let clipboard = UUID()
        precondition(state.beginClipboard(token: clipboard))
        precondition(state.current == .clipboardPreparing(clipboard))
        precondition(state.markClipboardPickerReady(token: clipboard))
        precondition(state.current == .clipboardPicking(clipboard))
        precondition(!state.beginCamera(token: UUID()))
        state.finish(token: clipboard)
        precondition(state.isIdle)

        let paste = UUID()
        precondition(state.beginPaste(token: paste))
        precondition(state.current == .pasting(paste))
        precondition(!state.beginCamera(token: UUID()))
        state.finish(token: paste)
        precondition(state.isIdle)

        let cancelledCamera = UUID()
        precondition(state.beginCamera(token: cancelledCamera))
        state.finish(token: cancelledCamera)
        precondition(state.isIdle)
        precondition(!state.markCameraReady(token: cancelledCamera))

        let screenshot = UUID()
        precondition(state.beginScreenshot(token: screenshot))
        precondition(state.current == .screenshotCapturing(screenshot))
        precondition(!state.beginCamera(token: UUID()))
        precondition(!state.beginClipboard(token: UUID()))
        precondition(!state.beginPaste(token: UUID()))
        state.finish(token: screenshot)
        precondition(state.isIdle)

        let photos = UUID()
        let photoPaste = UUID()
        precondition(state.beginPhotoPicker(token: photos))
        precondition(state.current == .photoPicking(photos))
        precondition(!state.beginCamera(token: UUID()))
        precondition(!state.transitionPhotoPickerToPaste(pickerToken: UUID(), pasteToken: photoPaste))
        precondition(state.transitionPhotoPickerToPaste(pickerToken: photos, pasteToken: photoPaste))
        precondition(state.current == .pasting(photoPaste))
        state.finish(token: photoPaste)
        precondition(state.isIdle)

        // A dismissed/cancelled picker may callback after a new presentation.
        let oldPicker = UUID()
        let newPicker = UUID()
        precondition(state.beginPhotoPicker(token: oldPicker))
        state.finish(token: oldPicker)
        precondition(state.beginPhotoPicker(token: newPicker))
        precondition(!state.transitionPhotoPickerToPaste(pickerToken: oldPicker, pasteToken: UUID()))
        state.finish(token: oldPicker)
        precondition(state.current == .photoPicking(newPicker))
        state.finish(token: newPicker)

        // A cold hold cancelled during graph/preview setup cannot mark a
        // replacement hold ready, or capture on behalf of that hold.
        let coldHold = UUID()
        let replacementHold = UUID()
        precondition(state.beginCamera(token: coldHold))
        state.finish(token: coldHold)
        precondition(state.beginCamera(token: replacementHold))
        precondition(!state.markCameraReady(token: coldHold))
        precondition(!state.beginCameraCapture(token: coldHold))
        precondition(state.markCameraReady(token: replacementHold))
        state.finish(token: replacementHold)

        final class FakePicker {}
        var warmCache = PreparedMediaResource<FakePicker>()
        precondition(!warmCache.isPrepared && warmCache.take() == nil)
        let first = FakePicker()
        warmCache.store(first)
        precondition(warmCache.isPrepared)
        precondition(warmCache.take() === first)
        precondition(!warmCache.isPrepared && warmCache.take() == nil)
        warmCache.store(FakePicker())
        warmCache.discard() // background / memory pressure
        precondition(!warmCache.isPrepared && warmCache.take() == nil)

        print("Native toolbar interaction lifecycle and media warmup cache: PASS")
    }
}
