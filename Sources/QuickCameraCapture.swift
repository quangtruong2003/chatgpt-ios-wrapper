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
    private var pendingZoom: (factor: CGFloat, lensIndex: Int, requestedAt: TimeInterval, callback: (CGFloat, String) -> Void)?
    private var zoomScheduled = false
    private var lastZoomMetricAt: TimeInterval = 0
    // These values are read only after the session has reported ready.
    private struct Lens {
        let device: AVCaptureDevice
        let base: Double
    }
    private var lenses: [Lens] = []
    private var activeLensIndex = 0
    private var orientation: AVCaptureVideoOrientation = .portrait
    private var lensTransition = false // protected by frameLock
    private var minimumFrameTime: TimeInterval = 0 // protected by frameLock
    private var frameLensIndex = 0 // protected by frameLock
    private var frameLensBases: [Double] = [] // protected by frameLock
    private var requestedLensIndex = 0 // protected by frameLock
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
            self.orientation = orientation
            // Every hold starts with the physical main camera, including after
            // a previous hold ended on telephoto or ultra-wide.
            if let wide = self.lenses.firstIndex(where: { $0.device.deviceType == .builtInWideAngleCamera }),
               self.activeLensIndex != wide, !self.selectLens(wide, displayed: 1) {
                self.cleanup()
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
                    self.lensTransition = false
                    self.minimumFrameTime = 0
                    self.frameLensIndex = self.activeLensIndex
                    self.requestedLensIndex = self.activeLensIndex
                    self.frameLensBases = self.lenses.map { $0.base }
                    self.acceptingFrames = true
                    self.frameLock.unlock()
                    self.output.setSampleBufferDelegate(self, queue: self.frames)
                    self.encoding.async { _ = self.context }
                    let start = ProcessInfo.processInfo.systemUptime
                    guard self.resetZoom() else {
                        self.cleanup()
                        DispatchQueue.main.async { ready(false, 1...1) }
                        return
                    }
                    self.session.startRunning()
                    let running = self.session.isRunning && !self.session.isInterrupted
                    if running { self.updateZoomRange() }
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
        // Discover native focal-length thresholds from the virtual camera,
        // but use physical inputs. A virtual input can silently keep using
        // the main sensor when focus/exposure makes telephoto a fallback.
        guard let wide = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else { return false }
        let types: [AVCaptureDevice.DeviceType] = [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera]
        let virtual = types.compactMap { AVCaptureDevice.default($0, for: .video, position: .back) }.first
        lenses = Self.discoverLenses(wide: wide, virtual: virtual)
        guard let wideIndex = lenses.firstIndex(where: { $0.device.deviceType == .builtInWideAngleCamera }),
              let input = try? AVCaptureDeviceInput(device: wide),
              session.canAddInput(input) else { return false }
        session.addInput(input)
        activeLensIndex = wideIndex
        cameraDevice = wide
        configurePreset()
        guard configureDevice(wide, localZoom: 1), session.canAddOutput(output) else { return false }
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

    private static func discoverLenses(wide: AVCaptureDevice, virtual: AVCaptureDevice?) -> [Lens] {
        if let virtual {
            // Apple documents switch-over factors in constituentDevices order.
            // Sorting devices independently could assign the wrong focal length.
            let devices = virtual.constituentDevices
            let factors = [1.0] + virtual.virtualDeviceSwitchOverVideoZoomFactors.map { $0.doubleValue }
            if devices.count == factors.count,
               let main = devices.firstIndex(where: { $0.deviceType == .builtInWideAngleCamera }),
               factors.allSatisfy({ $0.isFinite && $0 > 0 }),
               zip(factors, factors.dropFirst()).allSatisfy({ $0.0 < $0.1 }) {
                return zip(devices, factors).map { Lens(device: $0.0, base: $0.1 / factors[main]) }
            }
        }
        // Some devices expose physical inputs without a matching virtual graph.
        // Derive a relative focal-length estimate from horizontal field of view.
        let wideFOV = Double(wide.activeFormat.videoFieldOfView) * .pi / 180
        var discovered = [Lens(device: wide, base: 1)]
        guard wideFOV > 0, wideFOV < .pi else { return discovered }
        for type in [AVCaptureDevice.DeviceType.builtInUltraWideCamera, .builtInTelephotoCamera] {
            guard let device = AVCaptureDevice.default(type, for: .video, position: .back) else { continue }
            let fov = Double(device.activeFormat.videoFieldOfView) * .pi / 180
            guard fov > 0, fov < .pi else { continue }
            let base = tan(wideFOV / 2) / tan(fov / 2)
            guard base.isFinite, (type == .builtInUltraWideCamera ? base < 0.95 : base > 1.05) else { continue }
            discovered.append(Lens(device: device, base: base))
        }
        return discovered.sorted { $0.base < $1.base }
    }

    private func configurePreset() {
        if session.canSetSessionPreset(.hd4K3840x2160) {
            session.sessionPreset = .hd4K3840x2160
        } else if session.canSetSessionPreset(.hd1920x1080) {
            session.sessionPreset = .hd1920x1080
        } else if session.canSetSessionPreset(.high) {
            session.sessionPreset = .high
        }
    }

    @discardableResult
    private func configureDevice(_ device: AVCaptureDevice, localZoom: CGFloat) -> Bool {
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.cancelVideoZoomRamp()
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
            device.videoZoomFactor = min(device.maxAvailableVideoZoomFactor, max(device.minAvailableVideoZoomFactor, localZoom))
            return true
        } catch { return false }
    }

    private func updateZoomRange() {
        guard let first = lenses.first, let last = lenses.last else { availableZoom = 1...1; return }
        let maximum = last.base * Double(last.device.activeFormat.videoMaxZoomFactor)
        availableZoom = CGFloat(first.base)...CGFloat(max(last.base, min(maximum, max(12, last.base))))
    }

    private func resetZoom() -> Bool {
        guard let device = cameraDevice else { availableZoom = 1...1; return false }
        updateZoomRange()
        return configureDevice(device, localZoom: 1)
    }

    // Reconfigure the existing session on its serial queue. Never leave a
    // virtual device free to substitute the wide sensor for telephoto.
    private func selectLens(_ index: Int, displayed: Double) -> Bool {
        guard lenses.indices.contains(index), let old = session.inputs.compactMap({ $0 as? AVCaptureDeviceInput }).first,
              let next = try? AVCaptureDeviceInput(device: lenses[index].device) else { return false }
        let target = lenses[index]
        let running = session.isRunning
        if running {
            frameLock.lock()
            lensTransition = true
            latestFrame = nil
            frameLock.unlock()
        }
        session.beginConfiguration()
        session.removeInput(old)
        let added = session.canAddInput(next)
        if added {
            session.addInput(next)
            configurePreset()
            // Set zoom before commit where possible to minimize a flash at 1× local.
            configureDevice(target.device, localZoom: CGFloat(displayed / target.base))
        } else if session.canAddInput(old) {
            session.addInput(old)
            configurePreset()
        }
        let restored = added || session.inputs.contains { $0 === old }
        session.commitConfiguration()
        guard restored else {
            logger.error("Could not restore camera input")
            cleanup()
            session.beginConfiguration()
            for input in session.inputs { session.removeInput(input) }
            for output in session.outputs { session.removeOutput(output) }
            session.commitConfiguration()
            configured = false
            return false
        }
        if let connection = output.connection(with: .video), connection.isVideoOrientationSupported {
            connection.videoOrientation = orientation
        }
        if added {
            activeLensIndex = index
            cameraDevice = target.device
            configureDevice(target.device, localZoom: CGFloat(displayed / target.base))
            logger.info("Physical lens changed: \(target.device.deviceType.rawValue, privacy: .public)")
        }
        if running {
            // Drop frames from the old graph, including those queued during
            // reconfiguration. Never attach an old-lens frame as a new one.
            frames.sync {}
            frameLock.lock()
            minimumFrameTime = ProcessInfo.processInfo.systemUptime
            frameLensIndex = activeLensIndex
            lensTransition = false
            frameLock.unlock()
        }
        return added
    }

    private func lensName(_ device: AVCaptureDevice) -> String {
        switch device.deviceType {
        case .builtInUltraWideCamera: return "Ultra Wide"
        case .builtInTelephotoCamera: return "Telephoto"
        default: return "Wide"
        }
    }

    /// Latest-wins queue: fast finger movements never enqueue hundreds of
    /// device configuration locks. Zoom changes the actual capture stream.
    func setZoom(_ factor: CGFloat, applied: @escaping (CGFloat, String) -> Void) {
        guard factor.isFinite else { return }
        frameLock.lock()
        guard acceptingFrames else { frameLock.unlock(); return }
        guard let plan = OpticalZoomPlan(bases: frameLensBases).resolve(Double(factor), currentIndex: requestedLensIndex) else {
            frameLock.unlock()
            return
        }
        requestedLensIndex = plan.index
        frameLock.unlock()
        zoomLock.lock()
        pendingZoom = (CGFloat(plan.factor), plan.index, ProcessInfo.processInfo.systemUptime, applied)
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
        guard let request, generation != nil, session.isRunning else { return }
        frameLock.lock()
        let active = acceptingFrames
        frameLock.unlock()
        guard active else { return }
        let displayed = min(availableZoom.upperBound, max(availableZoom.lowerBound, request.factor))
        if request.lensIndex != activeLensIndex {
            _ = selectLens(request.lensIndex, displayed: Double(displayed))
        }
        guard generation != nil, session.isRunning, let device = cameraDevice, lenses.indices.contains(activeLensIndex) else { return }
        let base = CGFloat(lenses[activeLensIndex].base)
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            var local = displayed / base
            // A 2× crop on a high-resolution main sensor is not a separate
            // physical lens. Snap to hardware-advertised native sampling modes
            // when the active format supports them, avoiding unnecessary upscaling.
            let nativeFactors = device.activeFormat.secondaryNativeResolutionZoomFactors
            if let native = nativeFactors.first(where: { abs(local - $0) <= min(0.05, $0 * 0.025) }) {
                local = native
            }
            let target = min(device.maxAvailableVideoZoomFactor, max(device.minAvailableVideoZoomFactor, local))
            if abs(device.videoZoomFactor-target) >= 0.001 { device.videoZoomFactor = target }
            let actual = device.videoZoomFactor * base
            let isNativeCrop = nativeFactors.contains { abs(device.videoZoomFactor - $0) < 0.002 }
            let lens = isNativeCrop && device.deviceType == .builtInWideAngleCamera ? "Wide (native crop)" : lensName(device)
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastZoomMetricAt >= 0.5 {
                lastZoomMetricAt = now
                let elapsed = Int((now - request.requestedAt) * 1000)
                logger.info("Camera zoom request-to-apply=\(elapsed, privacy: .public) ms")
            }
            DispatchQueue.main.async { request.callback(actual, lens) }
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
        if acceptingFrames, !lensTransition, exposureTime >= minimumFrameTime { latestFrame = (buffer, exposureTime) }
        frameLock.unlock()
    }

    var hasFreshFrame: Bool {
        frameLock.lock()
        defer { frameLock.unlock() }
        guard acceptingFrames, !lensTransition, let frame = latestFrame else { return false }
        return ProcessInfo.processInfo.systemUptime - frame.time <= Self.maximumFrameAge
    }

    /// Synchronously freeze the newest frame already delivered at finger-up.
    /// The expensive conversion and session stop happen off the main thread.
    /// Never request a second exposure after the user has moved the phone.
    func capture(_ completion: @escaping (Data?) -> Void) {
        frameLock.lock()
        let frame = acceptingFrames && !lensTransition && frameLensIndex == requestedLensIndex ? latestFrame : nil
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
