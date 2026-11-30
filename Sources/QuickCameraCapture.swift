import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers
import OSLog

/// Reuse a configured, stopped session between deliberate holds. All capture/session operations
/// run on a serial queue; callbacks arrive on main. No audio input or recording.
final class QuickCameraCapture: NSObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "com.quangtruong.chatgptweb.quick-camera", qos: .userInitiated)
    private var generation: UUID?
    private var configured = false
    private var activePhotoID: Int64?
    private let logger = Logger(subsystem: "com.quangtruong.chatgptweb", category: "QuickCamera")
    private var completion: ((Data?) -> Void)?
    private var photoData: Data?
    private var observers: [NSObjectProtocol] = []

    func start(orientation: AVCaptureVideoOrientation, preparePreview: @escaping () -> Bool,
               interrupted: @escaping () -> Void, ready: @escaping (Bool) -> Void) {
        queue.async {
            guard self.generation == nil else {
                DispatchQueue.main.async { ready(false) }
                return
            }
            let generation = UUID()
            self.generation = generation
            let begin = ProcessInfo.processInfo.systemUptime
            let reused = self.configured
            if !self.configured { self.configured = self.configure() }
            guard self.configured else {
                self.generation = nil
                DispatchQueue.main.async { ready(false) }
                return
            }
            if let connection = self.output.connection(with: .video), connection.isVideoOrientationSupported {
                connection.videoOrientation = orientation
            }
            let configuredMS = Int((ProcessInfo.processInfo.systemUptime - begin) * 1000)
            self.logger.info("Camera graph reused=\(reused, privacy: .public) setup=\(configuredMS, privacy: .public) ms")
            // Connect the preview BEFORE starting the camera pipeline. Do not
            // make the main thread attach a layer while startRunning is blocking.
            DispatchQueue.main.async {
                let wantsPreview = preparePreview()
                self.queue.async {
                    guard self.generation == generation else { return }
                    guard wantsPreview else { self.cleanup(); return }
                    for name in [AVCaptureSession.wasInterruptedNotification, AVCaptureSession.runtimeErrorNotification] {
                        let observer = NotificationCenter.default.addObserver(forName: name, object: self.session, queue: .main) { _ in interrupted() }
                        self.observers.append(observer)
                    }
                    let start = ProcessInfo.processInfo.systemUptime
                    self.session.startRunning()
                    let running = self.session.isRunning && !self.session.isInterrupted
                    let elapsed = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
                    self.logger.info("Camera startRunning=\(elapsed, privacy: .public) ms")
                    if !running { self.cleanup() }
                    DispatchQueue.main.async { ready(running) }
                }
            }
        }
    }

    private func configure() -> Bool {
        session.beginConfiguration()
        var success = false
        defer {
            if !success {
                for input in session.inputs { session.removeInput(input) }
                for output in session.outputs { session.removeOutput(output) }
            }
            session.commitConfiguration()
        }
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
        success = true
        return true
    }

    func capture(_ completion: @escaping (Data?) -> Void) {
        queue.async {
            guard self.generation != nil, self.session.isRunning, !self.session.isInterrupted, self.completion == nil else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            self.completion = completion
            guard self.output.availablePhotoCodecTypes.contains(.jpeg) else { self.finish(nil); return }
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            settings.photoQualityPrioritization = .balanced
            let id = settings.uniqueID
            self.activePhotoID = id
            self.output.capturePhoto(with: settings, delegate: self)
            // A previous capture timeout must not terminate a newer hold.
            self.queue.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self, self.activePhotoID == id else { return }
                self.finish(nil)
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        let id = photo.resolvedSettings.uniqueID
        queue.async {
            guard self.activePhotoID == id else { return }
            self.photoData = data
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        let id = resolvedSettings.uniqueID
        queue.async {
            guard self.activePhotoID == id else { return }
            self.finish(error == nil ? self.photoData : nil)
        }
    }

    private func finish(_ data: Data?) {
        guard let callback = completion else { return }
        completion = nil
        photoData = nil
        cleanup()
        let prepared = data.flatMap { Self.prepareJPEG($0) }
        DispatchQueue.main.async { callback(prepared) }
    }

    func stop() {
        queue.async {
            self.completion = nil
            self.photoData = nil
            self.cleanup()
        }
    }

    private func cleanup() {
        generation = nil
        activePhotoID = nil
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
