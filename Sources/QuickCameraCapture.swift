import AVFoundation
import Foundation

/// One rear-camera session per deliberate hold. All capture/session operations
/// run on a serial queue; callbacks arrive on main. No audio input or recording.
final class QuickCameraCapture: NSObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "com.quangtruong.chatgptweb.quick-camera", qos: .userInitiated)
    private var stopped = false
    private var completion: ((Data?) -> Void)?
    private var photoData: Data?

    func start(orientation: AVCaptureVideoOrientation, ready: @escaping (Bool) -> Void) {
        queue.async {
            guard !self.stopped else { return }
            let configured = self.configure(orientation: orientation)
            if configured { self.session.startRunning() }
            let running = configured && self.session.isRunning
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
        guard session.canAddOutput(output) else { return false }
        session.addOutput(output)
        if let connection = output.connection(with: .video), connection.isVideoOrientationSupported {
            connection.videoOrientation = orientation
        }
        return true
    }

    func capture(_ completion: @escaping (Data?) -> Void) {
        queue.async {
            guard !self.stopped, self.session.isRunning, self.completion == nil else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            self.completion = completion
            guard self.output.availablePhotoCodecTypes.contains(.jpeg) else { self.finish(nil); return }
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            settings.photoQualityPrioritization = .speed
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
        if session.isRunning { session.stopRunning() }
        DispatchQueue.main.async { callback(data) }
    }

    func stop() {
        queue.async {
            self.stopped = true
            self.completion = nil
            if self.session.isRunning { self.session.stopRunning() }
        }
    }
}
