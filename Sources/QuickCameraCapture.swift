import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers
import OSLog
import CoreImage
import CoreVideo
import CoreMedia

/// Reuse a configured, stopped session between deliberate holds. All capture/session operations
/// run on a serial queue; callbacks arrive on main. No audio input or recording.
final class QuickCameraCapture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let frames = DispatchQueue(label: "com.quangtruong.chatgptweb.camera-frames", qos: .userInteractive)
    private let encoding = DispatchQueue(label: "com.quangtruong.chatgptweb.camera-encode", qos: .userInitiated)
    private let frameLock = NSLock()
    private var acceptingFrames = false
    private var latestFrame: (buffer: CVPixelBuffer, time: TimeInterval)?
    // CIContext initialization may allocate GPU resources. Create it on the
    // encoding queue, not on the main thread at the start of a hold.
    private lazy var context = CIContext(options: [.cacheIntermediates: false])
    private static let maximumFrameAge: TimeInterval = 0.25
    private let queue = DispatchQueue(label: "com.quangtruong.chatgptweb.quick-camera", qos: .userInitiated)
    private var generation: UUID?
    private var configured = false
    private var cameraDevice: AVCaptureDevice?
    private let zoomLock = NSLock()
    private var pendingZoom: (factor: CGFloat, callback: (CGFloat) -> Void)?
    private var zoomScheduled = false
    // These values are read only after the session has reported ready.
    private var availableZoom: CGFloat = 1
    private let logger = Logger(subsystem: "com.quangtruong.chatgptweb", category: "QuickCamera")
    private var observers: [NSObjectProtocol] = []

    func start(orientation: AVCaptureVideoOrientation, preparePreview: @escaping () -> Bool,
               interrupted: @escaping () -> Void, ready: @escaping (Bool, CGFloat) -> Void) {
        queue.async {
            guard self.generation == nil else {
                DispatchQueue.main.async { ready(false, 1) }
                return
            }
            let generation = UUID()
            self.generation = generation
            let begin = ProcessInfo.processInfo.systemUptime
            let reused = self.configured
            if !self.configured { self.configured = self.configure() }
            guard self.configured else {
                self.generation = nil
                DispatchQueue.main.async { ready(false, 1) }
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
                    self.frameLock.lock()
                    self.latestFrame = nil
                    self.acceptingFrames = true
                    self.frameLock.unlock()
                    self.output.setSampleBufferDelegate(self, queue: self.frames)
                    self.encoding.async { _ = self.context }
                    let start = ProcessInfo.processInfo.systemUptime
                    self.resetZoom()
                    self.session.startRunning()
                    let running = self.session.isRunning && !self.session.isInterrupted
                    if running, let device = self.cameraDevice {
                        self.availableZoom = max(1, min(self.availableZoom, device.maxAvailableVideoZoomFactor))
                    }
                    let maximumZoom = self.availableZoom
                    let elapsed = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
                    self.logger.info("Camera startRunning=\(elapsed, privacy: .public) ms")
                    if !running { self.cleanup() }
                    DispatchQueue.main.async { ready(running, maximumZoom) }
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
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return false }
        session.addInput(input)
        cameraDevice = device
        // Video frames are already exposed at preview cadence. Prefer 4K
        // for document detail, falling back to Full HD on older hardware.
        if session.canSetSessionPreset(.hd4K3840x2160) {
            session.sessionPreset = .hd4K3840x2160
        } else if session.canSetSessionPreset(.hd1920x1080) {
            session.sessionPreset = .hd1920x1080
        } else if session.canSetSessionPreset(.high) {
            session.sessionPreset = .high
        }
        if (try? device.lockForConfiguration()) != nil {
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
            device.unlockForConfiguration()
        }
        guard session.canAddOutput(output) else { return false }
        session.addOutput(output)
        output.alwaysDiscardsLateVideoFrames = true
        // Keep sensor/video resolution rather than display-sized output buffers.
        output.automaticallyConfiguresOutputBufferDimensions = false
        output.deliversPreviewSizedOutputBuffers = false
        let formats = output.availableVideoPixelFormatTypes
        if let format = [kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                         kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                         kCVPixelFormatType_32BGRA].first(where: { formats.contains($0) }) {
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: format]
        }
        success = true
        return true
    }

    private func resetZoom() {
        guard let device = cameraDevice else { availableZoom = 1; return }
        availableZoom = max(1, min(8, device.maxAvailableVideoZoomFactor))
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.cancelVideoZoomRamp()
            device.videoZoomFactor = max(device.minAvailableVideoZoomFactor, min(1, device.maxAvailableVideoZoomFactor))
        } catch { availableZoom = 1 }
    }

    /// Latest-wins queue: fast finger movements never enqueue hundreds of
    /// device configuration locks. Zoom changes the actual capture stream.
    func setZoom(_ factor: CGFloat, applied: @escaping (CGFloat) -> Void) {
        guard factor.isFinite else { return }
        zoomLock.lock()
        pendingZoom = (factor, applied)
        let schedule = !zoomScheduled
        zoomScheduled = true
        zoomLock.unlock()
        if schedule { queue.async { self.applyPendingZoom() } }
    }

    private func applyPendingZoom() {
        zoomLock.lock()
        let request = pendingZoom
        pendingZoom = nil
        zoomScheduled = false
        zoomLock.unlock()
        guard let request, generation != nil, session.isRunning, let device = cameraDevice else { return }
        frameLock.lock()
        let active = acceptingFrames
        frameLock.unlock()
        guard active else { return }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            let target = min(availableZoom, max(device.minAvailableVideoZoomFactor, request.factor))
            if abs(device.videoZoomFactor-target) >= 0.005 { device.videoZoomFactor = target }
            let actual = device.videoZoomFactor
            DispatchQueue.main.async { request.callback(actual) }
        } catch { return }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        // Reject stale delivery from a backed-up camera pipeline when its
        // presentation timestamp shares the host clock.
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let hostAge = CMTimeGetSeconds(CMTimeSubtract(CMClockGetTime(CMClockGetHostTimeClock()), pts))
        if hostAge.isFinite, hostAge >= Self.maximumFrameAge, hostAge < 5 { return }
        let now = ProcessInfo.processInfo.systemUptime
        let exposureTime = (hostAge.isFinite && hostAge >= 0 && hostAge < 5) ? now - hostAge : now
        frameLock.lock()
        if acceptingFrames { latestFrame = (buffer, exposureTime) }
        frameLock.unlock()
    }

    var hasFreshFrame: Bool {
        frameLock.lock()
        defer { frameLock.unlock() }
        guard acceptingFrames, let frame = latestFrame else { return false }
        return ProcessInfo.processInfo.systemUptime - frame.time <= Self.maximumFrameAge
    }

    /// Synchronously freeze the newest frame already delivered at finger-up.
    /// The expensive conversion and session stop happen off the main thread.
    /// Never request a second exposure after the user has moved the phone.
    func capture(_ completion: @escaping (Data?) -> Void) {
        frameLock.lock()
        let frame = acceptingFrames ? latestFrame : nil
        acceptingFrames = false
        latestFrame = nil
        let age = frame.map { ProcessInfo.processInfo.systemUptime - $0.time }
        frameLock.unlock()
        queue.async { self.cleanup() }
        guard let frame, let age, age <= Self.maximumFrameAge else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        logger.info("Frozen preview frame age=\(Int(age * 1000), privacy: .public) ms")
        encoding.async {
            let result = autoreleasepool { Self.prepareFrame(frame.buffer, context: self.context) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    func stop() {
        frameLock.lock()
        acceptingFrames = false
        latestFrame = nil
        frameLock.unlock()
        queue.async { self.cleanup() }
    }

    private func cleanup() {
        guard generation != nil || session.isRunning else { return }
        generation = nil
        zoomLock.lock()
        pendingZoom = nil
        zoomLock.unlock()
        frameLock.lock()
        acceptingFrames = false
        latestFrame = nil
        frameLock.unlock()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        output.setSampleBufferDelegate(nil, queue: nil)
        if session.isRunning { session.stopRunning() }
        // Drain queued callbacks before a subsequent hold can enable frames.
        frames.sync {}
    }

    static func prepareFrame(_ buffer: CVPixelBuffer, context: CIContext) -> Data? {
        let image = CIImage(cvPixelBuffer: buffer)
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return nil }
        let scale = min(1, 2560 / max(extent.width, extent.height))
        let resized = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let rect = CGRect(x: 0, y: 0, width: floor(resized.extent.width), height: floor(resized.extent.height))
        guard let cgImage = context.createCGImage(resized, from: rect) else { return nil }
        return encodeJPEG(cgImage)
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
        return encodeJPEG(image)
    }

    private static func encodeJPEG(_ image: CGImage) -> Data? {
        for quality in [0.94, 0.85, 0.70] {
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
