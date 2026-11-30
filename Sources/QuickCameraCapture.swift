import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// One rear-camera session per deliberate hold. All capture/session operations
/// run on a serial queue; callbacks arrive on main. No audio input or recording.
final class QuickCameraCapture: NSObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "com.quangtruong.chatgptweb.quick-camera", qos: .userInitiated)
    private var stopped = false
    private var completion: ((Data?) -> Void)?
    private var photoData: Data?
    private var observers: [NSObjectProtocol] = []

    func start(orientation: AVCaptureVideoOrientation, interrupted: @escaping () -> Void,
               ready: @escaping (Bool) -> Void) {
        queue.async {
            guard !self.stopped else { return }
            let configured = self.configure(orientation: orientation)
            if configured {
                for name in [AVCaptureSession.wasInterruptedNotification, AVCaptureSession.runtimeErrorNotification] {
                    let observer = NotificationCenter.default.addObserver(forName: name, object: self.session, queue: .main) { _ in interrupted() }
                    self.observers.append(observer)
                }
                self.session.startRunning()
            }
            let running = configured && self.session.isRunning && !self.session.isInterrupted
            DispatchQueue.main.async { ready(running) }
        }
    }

    private func configure(orientation: AVCaptureVideoOrientation) -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if session.canSetSessionPreset(.photo) { session.sessionPreset = .photo }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return false }
        session.addInput(input)
        if (try? device.lockForConfiguration()) != nil {
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
            device.unlockForConfiguration()
        }
        guard session.canAddOutput(output) else { return false }
        session.addOutput(output)
        output.maxPhotoQualityPrioritization = .balanced
        if let connection = output.connection(with: .video), connection.isVideoOrientationSupported {
            connection.videoOrientation = orientation
        }
        return true
    }

    func capture(_ completion: @escaping (Data?) -> Void) {
        queue.async {
            guard !self.stopped, self.session.isRunning, !self.session.isInterrupted, self.completion == nil else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            self.completion = completion
            guard self.output.availablePhotoCodecTypes.contains(.jpeg) else { self.finish(nil); return }
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            settings.photoQualityPrioritization = .balanced
            self.output.capturePhoto(with: settings, delegate: self)
            // Defensive cleanup if the capture service is interrupted.
            self.queue.asyncAfter(deadline: .now() + 8) { [weak self] in
                self?.finish(nil)
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        queue.async { self.photoData = data }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        queue.async { self.finish(error == nil ? self.photoData : nil) }
    }

    private func finish(_ data: Data?) {
        guard let callback = completion else { return }
        completion = nil
        photoData = nil
        stopped = true
        cleanup()
        let prepared = data.flatMap { Self.prepareJPEG($0) }
        DispatchQueue.main.async { callback(prepared) }
    }

    func stop() {
        queue.async {
            self.stopped = true
            self.completion = nil
            self.photoData = nil
            self.cleanup()
        }
    }

    private func cleanup() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        if session.isRunning { session.stopRunning() }
    }

    /// Decode with EXIF orientation applied, then re-encode without original
    /// metadata. Bounded dimensions reduce transfer cost while retaining detail.
    static func prepareJPEG(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2560,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        for quality in [0.90, 0.75, 0.55] {
            let result = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(result as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            if CGImageDestinationFinalize(destination), result.length <= 8 * 1024 * 1024 {
                return result as Data
            }
        }
        return nil
    }
}
