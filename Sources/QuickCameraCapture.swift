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
    private var pendingZoom: (factor: CGFloat, requestedAt: TimeInterval, callback: (CGFloat) -> Void)?
    private var zoomScheduled = false
    private var lastZoomMetricAt: TimeInterval = 0
    // These values are read only after the session has reported ready.
    private var zoomScale: CGFloat = 1
    private var availableZoom: ClosedRange<CGFloat> = 1...1
    private let logger = Logger(subsystem: "com.quangtruong.chatgptweb", category: "QuickCamera")
    private var observers: [NSObjectProtocol] = []

    func start(orientation: AVCaptureVideoOrientation, preparePreview: @escaping () -> Bool,
               interrupted: @escaping () -> Void, ready: @escaping (Bool, ClosedRange<CGFloat>) -> Void) {
        queue.async {
            guard self.generation == nil else {
                DispatchQueue.main.async { ready(false, 1...1) }
                return
            }
            let generation = UUID()
            self.generation = generation
            let begin = ProcessInfo.processInfo.systemUptime
            let reused = self.configured
            if !self.configured { self.configured = self.configure() }
            guard self.configured else {
                self.generation = nil
                DispatchQueue.main.async { ready(false, 1...1) }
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
                        self.updateZoomRange(device)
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
        // Prefer a virtual rear device so AVFoundation can select the appropriate
        // physical constituent at each focal length without rebuilding the session.
        let types: [AVCaptureDevice.DeviceType] = [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
        let devices = types.compactMap { AVCaptureDevice.default($0, for: .video, position: .back) }
        guard let device = devices.first(where: { candidate in
            guard let input = try? AVCaptureDeviceInput(device: candidate) else { return false }
            return session.canAddInput(input)
        }),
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

    private func updateZoomRange(_ device: AVCaptureDevice) {
        // On ultra-wide virtual devices the first switch-over is the wide
        // camera (displayed 1×). The device's native 1.0 is ultra-wide.
        let hasUltraWide = device.constituentDevices.contains { $0.deviceType == .builtInUltraWideCamera }
        let wide = hasUltraWide ? CGFloat(device.virtualDeviceSwitchOverVideoZoomFactors.first?.doubleValue ?? 1) : 1
        zoomScale = 1 / max(1, wide)
        let minimum = device.minAvailableVideoZoomFactor * zoomScale
        let maximum = max(minimum, device.maxAvailableVideoZoomFactor * zoomScale)
        // Keep every native switch-over reachable; avoid extreme digital crop
        // when the hardware advertises very large zoom limits.
        let longestLens = CGFloat(device.virtualDeviceSwitchOverVideoZoomFactors.last?.doubleValue ?? 1) * zoomScale
        availableZoom = minimum...max(minimum, min(maximum, max(12, longestLens)))
    }

    private func resetZoom() {
        guard let device = cameraDevice else { availableZoom = 1...1; return }
        updateZoomRange(device)
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.cancelVideoZoomRamp()
            device.videoZoomFactor = min(device.maxAvailableVideoZoomFactor, max(device.minAvailableVideoZoomFactor, 1 / zoomScale))
        } catch { availableZoom = 1...1 }
    }

    /// Latest-wins queue: fast finger movements never enqueue hundreds of
    /// device configuration locks. Zoom changes the actual capture stream.
    func setZoom(_ factor: CGFloat, applied: @escaping (CGFloat) -> Void) {
        guard factor.isFinite else { return }
        zoomLock.lock()
        pendingZoom = (factor, ProcessInfo.processInfo.systemUptime, applied)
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
            let displayed = min(availableZoom.upperBound, max(availableZoom.lowerBound, request.factor))
            let target = min(device.maxAvailableVideoZoomFactor, max(device.minAvailableVideoZoomFactor, displayed / zoomScale))
            if abs(device.videoZoomFactor-target) >= 0.005 { device.videoZoomFactor = target }
            let actual = device.videoZoomFactor * zoomScale
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastZoomMetricAt >= 0.5 {
                lastZoomMetricAt = now
                let elapsed = Int((now - request.requestedAt) * 1000)
                logger.info("Camera zoom request-to-apply=\(elapsed, privacy: .public) ms")
            }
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
        zoomScheduled = false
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
