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
    private let frames = DispatchQueue(label: "com.quangtruong.chatgptweb.camera-frames", qos: .userInitiated)
    private let encoding = DispatchQueue(label: "com.quangtruong.chatgptweb.camera-encode", qos: .userInitiated)
    private let frameLock = NSLock()
    private var acceptingFrames = false
    private var latestFrame: (buffer: CVPixelBuffer, time: TimeInterval)?
    // CIContext initialization may allocate GPU resources. Create it on the
    // encoding queue, not on the main thread at the start of a hold.
    private static let maximumFrameAge: TimeInterval = 0.25
    private let queue = DispatchQueue(label: "com.quangtruong.chatgptweb.quick-camera", qos: .userInitiated)
    private var generation: UUID?
    private var configured = false
    private var cameraDevice: AVCaptureDevice?
    private let zoomLock = NSLock()
    private var pendingZoom: (factor: CGFloat, callback: ((CGFloat, String) -> Void)?)?
    private var zoomScheduled = false
    private var zoomScale: CGFloat = 1
    private var nativeBases: [Double] = [1]
    private var currentOpticalIndex: Int?
    private var availableZoom: ClosedRange<CGFloat> = 1...1
    private var economicalCapture = false
    private var lastZoomAppliedAt: TimeInterval = 0
    private var zoomUpdateInterval = 1.0 / 30
    private static var powerPolicy: CameraPowerPolicy {
        let info = ProcessInfo.processInfo
        return CameraPowerPolicy(lowPower: info.isLowPowerModeEnabled, thermalLevel: info.thermalState.rawValue)
    }
    private static var conserveEnergy: Bool { powerPolicy.economicalResolution }
    private let logger = Logger(subsystem: "com.quangtruong.chatgptweb", category: "QuickCamera")
    private var observers: [NSObjectProtocol] = []
    private var lensObservation: NSKeyValueObservation?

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
            // Apply resolution changes only while stopped; never rebuild the
            // capture graph as a finger crosses an optical focal length.
            if self.economicalCapture != Self.conserveEnergy {
                self.session.beginConfiguration()
                self.configurePreset()
                self.session.commitConfiguration()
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
                    let start = ProcessInfo.processInfo.systemUptime
                    guard self.resetZoom() else {
                        self.cleanup()
                        DispatchQueue.main.async { ready(false, 1...1) }
                        return
                    }
                    self.session.startRunning()
                    let running = self.session.isRunning && !self.session.isInterrupted
                    if running {
                        self.updateZoomRange()
                        self.applyFrameRate()
                        if let device = self.cameraDevice, device.isVirtualDevice {
                            // Log only real constituent transitions for physical-device
                            // diagnostics; never poll the lens or update UI per frame.
                            self.lensObservation = device.observe(\.activePrimaryConstituent, options: [.initial, .new]) { [weak self] device, _ in
                                guard let self, let lens = device.activePrimaryConstituent else { return }
                                self.logger.info("Active optical constituent: \(lens.deviceType.rawValue, privacy: .public)")
                            }
                        }
                        for name in [ProcessInfo.thermalStateDidChangeNotification, .NSProcessInfoPowerStateDidChange] {
                            self.observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                                guard let self else { return }
                                self.queue.async {
                                    guard self.generation == generation, self.session.isRunning else { return }
                                    self.applyFrameRate()
                                }
                            })
                        }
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
        // A virtual device keeps one ISP/capture graph across optical changes.
        // Restricted switching below favors the focal length over opportunistic
        // focus/exposure-driven fallback without removing the active input.
        let types: [AVCaptureDevice.DeviceType] = [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
        let devices = types.compactMap { AVCaptureDevice.default($0, for: .video, position: .back) }
        guard let input = devices.lazy.compactMap({ try? AVCaptureDeviceInput(device: $0) })
            .first(where: { session.canAddInput($0) }) else { return false }
        session.addInput(input)
        cameraDevice = input.device
        configurePreset()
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

    private func configurePreset() {
        economicalCapture = Self.conserveEnergy
        if !economicalCapture, session.canSetSessionPreset(.hd4K3840x2160) {
            session.sessionPreset = .hd4K3840x2160
        } else if session.canSetSessionPreset(.hd1920x1080) {
            session.sessionPreset = .hd1920x1080
        } else if session.canSetSessionPreset(.high) {
            session.sessionPreset = .high
        }
    }

    private func updateZoomRange() {
        guard let device = cameraDevice else { availableZoom = 1...1; return }
        let switches = device.virtualDeviceSwitchOverVideoZoomFactors.map { $0.doubleValue }
        let wide = device.constituentDevices.contains { $0.deviceType == .builtInUltraWideCamera } ? (switches.first ?? 1) : 1
        zoomScale = 1 / CGFloat(max(1, wide))
        nativeBases = ([1.0] + switches).map { $0 * Double(zoomScale) }
        let minimum = device.minAvailableVideoZoomFactor * zoomScale
        let maximum = device.maxAvailableVideoZoomFactor * zoomScale
        availableZoom = minimum...max(minimum, min(maximum, max(12, CGFloat(nativeBases.last ?? 1))))
    }

    private func resetZoom() -> Bool {
        guard let device = cameraDevice else { availableZoom = 1...1; return false }
        updateZoomRange()
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.cancelVideoZoomRamp()
            if device.primaryConstituentDeviceSwitchingBehavior != .unsupported {
                device.setPrimaryConstituentDeviceSwitchingBehavior(.restricted, restrictedSwitchingBehaviorConditions: [])
                // Empty is a valid subset of supported fallbacks. Retain the
                // optical lens selected by zoom instead of silently cropping wide.
                if !device.fallbackPrimaryConstituentDevices.isEmpty {
                    device.fallbackPrimaryConstituentDevices = []
                }
            }
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
            device.videoZoomFactor = min(device.maxAvailableVideoZoomFactor, max(device.minAvailableVideoZoomFactor, 1 / zoomScale))
            currentOpticalIndex = nativeBases.firstIndex(where: { abs($0 - 1.0) < 0.05 }) ?? 0
            lastZoomAppliedAt = 0
            return true
        } catch { return false }
    }

    private func applyFrameRate() {
        guard let device = cameraDevice else { return }
        let policy = Self.powerPolicy
        zoomUpdateInterval = policy.zoomUpdateInterval
        let desired = policy.targetFrameRate
        let ranges = device.activeFormat.videoSupportedFrameRateRanges
        guard let rate = [desired, 20, 24, 30].filter({ $0 >= desired }).first(where: { candidate in
            ranges.contains { $0.minFrameRate <= Double(candidate) && Double(candidate) <= $0.maxFrameRate }
        }) else { return }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if #available(iOS 18.0, *), device.isAutoVideoFrameRateEnabled {
                device.isAutoVideoFrameRateEnabled = false
            }
            let duration = CMTime(value: 1, timescale: rate)
            // Keep activeVideoMinFrameDuration <= activeVideoMaxFrameDuration at
            // every step when stepping either down or back up across thermal/power states.
            if CMTimeCompare(duration, device.activeVideoMaxFrameDuration) > 0 {
                device.activeVideoMaxFrameDuration = duration
                if device.activeVideoMinFrameDuration != duration {
                    device.activeVideoMinFrameDuration = duration
                }
            } else {
                if device.activeVideoMinFrameDuration != duration {
                    device.activeVideoMinFrameDuration = duration
                }
                if device.activeVideoMaxFrameDuration != duration {
                    device.activeVideoMaxFrameDuration = duration
                }
            }
        } catch { return }
    }

    private func lensName(_ device: AVCaptureDevice) -> String {
        switch (device.activePrimaryConstituent ?? device).deviceType {
        case .builtInUltraWideCamera: return "Ultra Wide"
        case .builtInTelephotoCamera: return "Telephoto"
        default: return "Wide"
        }
    }

    /// Latest-wins, at most one hardware update per preview frame. No graph
    /// reconfiguration or UI layout is performed while zooming.
    func setZoom(_ factor: CGFloat, applied: ((CGFloat, String) -> Void)? = nil) {
        guard factor.isFinite else { return }
        frameLock.lock()
        let active = acceptingFrames
        frameLock.unlock()
        guard active else { return }
        zoomLock.lock()
        pendingZoom = (factor, applied)
        let schedule = !zoomScheduled
        zoomScheduled = true
        zoomLock.unlock()
        if schedule { queue.async { self.applyPendingZoom() } }
    }

    private func applyPendingZoom() {
        guard generation != nil, session.isRunning else {
            zoomLock.lock(); pendingZoom = nil; zoomScheduled = false; zoomLock.unlock()
            return
        }
        let remaining = zoomUpdateInterval - (ProcessInfo.processInfo.systemUptime - lastZoomAppliedAt)
        if remaining > 0 {
            let token = generation
            queue.asyncAfter(deadline: .now() + remaining) {
                guard self.generation == token else { return }
                self.applyPendingZoom()
            }
            return
        }
        zoomLock.lock()
        let request = pendingZoom
        pendingZoom = nil
        zoomScheduled = false
        zoomLock.unlock()
        frameLock.lock()
        let active = acceptingFrames
        frameLock.unlock()
        guard active, let request, let device = cameraDevice else { return }
        lastZoomAppliedAt = ProcessInfo.processInfo.systemUptime
        let displayed = min(availableZoom.upperBound, max(availableZoom.lowerBound, request.factor))
        let resolved = OpticalZoomPlan(bases: nativeBases).resolve(Double(displayed), currentIndex: currentOpticalIndex)
        currentOpticalIndex = resolved?.index
        let optical = resolved?.factor ?? Double(displayed)
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            var local = CGFloat(optical) / zoomScale
            if let native = device.activeFormat.secondaryNativeResolutionZoomFactors.first(where: { abs(local - $0) <= min(0.05, $0 * 0.025) }) {
                local = native
            }
            let target = min(device.maxAvailableVideoZoomFactor, max(device.minAvailableVideoZoomFactor, local))
            if abs(device.videoZoomFactor - target) >= 0.001 {
                device.videoZoomFactor = target
            }
            if let callback = request.callback {
                let actual = device.videoZoomFactor * zoomScale
                let lens = lensName(device)
                DispatchQueue.main.async { callback(actual, lens) }
            }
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
            let result = autoreleasepool {
                let context = CIContext(options: [.cacheIntermediates: false])
                return Self.prepareFrame(frame.buffer, context: context)
            }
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
        lensObservation?.invalidate()
        lensObservation = nil
        currentOpticalIndex = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        output.setSampleBufferDelegate(nil, queue: nil)
        if session.isRunning { session.stopRunning() }
        // Drain queued callbacks before a subsequent hold can enable frames.
        frames.sync {}
    }

    static func prepareFrame(_ buffer: CVPixelBuffer, context: CIContext) -> Data? {
        let raw = CIImage(cvPixelBuffer: buffer)
        let extent = raw.extent
        guard extent.width > 0, extent.height > 0 else { return nil }
        let normalized = extent.origin == .zero ? raw :
            raw.transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
        let scale = min(1, 2560 / max(extent.width, extent.height))
        let resized = scale < 1 ? normalized.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) : normalized
        let rect = CGRect(x: 0, y: 0, width: max(1, floor(resized.extent.width)), height: max(1, floor(resized.extent.height)))
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let cgImage = context.createCGImage(resized, from: rect, format: .RGBA8, colorSpace: colorSpace) else { return nil }
        return ImagePreviewFile.encodeJPEG(cgImage)
    }

    /// Decode with EXIF orientation applied, then re-encode without original
    /// metadata. Bounded dimensions reduce transfer cost while retaining detail.
    static func prepareJPEG(_ data: Data) -> Data? {
        guard let normalized = ImagePreviewFile.normalizeForWebAttachment(data, maxOutputBytes: 8 * 1024 * 1024, maxDimension: 2560) else { return nil }
        if normalized.type == .jpeg { return normalized.data }
        guard let source = CGImageSourceCreateWithData(normalized.data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return ImagePreviewFile.encodeJPEG(image)
    }
}
