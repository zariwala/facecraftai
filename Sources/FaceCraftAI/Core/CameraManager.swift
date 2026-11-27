@preconcurrency import AVFoundation
import CoreImage
import CoreVideo
import Foundation
import Metal
import Photos
import UIKit

public final class CameraManager: NSObject, ObservableObject, @unchecked Sendable {
    @Published public var isRunning = false
    @Published public var isRecording = false
    @Published public var isPaused = false
    @Published public var trackingConfidence: Float = 0
    @Published public var statusMessage: String?
    @Published public var usingFrontCamera = true
    @Published public var showOriginal = false
    @Published public var hasCustomBackground = false
    @Published public var zoomFactor: CGFloat = 1.0
    @Published public var settings = BeautyPreset.builtIn[1].settings // Studio preset active on launch

    public let beautyEngine: BeautyEngine?
    public var onProcessedTexture: ((MTLTexture) -> Void)?

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.facecraft.ai.camera.session")
    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private let faceTracker = FaceTracker()
    private let recorder = VideoRecorder()

    private var videoInput: AVCaptureDeviceInput?
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    private var lastFrameWidth = 1080
    private var lastFrameHeight = 1920
    private var shouldCaptureStill = false
    private let ciContext = CIContext()

    public override init() {
        self.beautyEngine = BeautyEngine()
        super.init()
    }

    public func start() {
        sessionQueue.async { [weak self] in
            guard let self, !self.session.isRunning else { return }
            self.configureSession(front: self.usingFrontCamera)
            self.session.startRunning()
            DispatchQueue.main.async {
                self.isRunning = self.session.isRunning
            }
        }
    }

    public func stop() {
        sessionQueue.async { [weak self] in
            guard let self, self.session.isRunning else { return }
            self.session.stopRunning()
            DispatchQueue.main.async {
                self.isRunning = false
            }
        }
    }

    public func switchCamera() {
        let nextFront = !usingFrontCamera
        usingFrontCamera = nextFront
        sessionQueue.async { [weak self] in
            self?.configureSession(front: nextFront)
        }
    }

    public func toggleRecording() {
        if isRecording {
            isRecording = false
            isPaused = false
            recorder.stopRecording { [weak self] result in
                DispatchQueue.main.async {
                    switch result {
                    case .success:
                        self?.statusMessage = "Saved to Photos (Watermark-free)"
                    case .failure(let error):
                        self?.statusMessage = "Save failed: \(error.localizedDescription)"
                    }
                }
            }
        } else {
            statusMessage = nil
            isPaused = false
            recorder.startRecording(width: lastFrameWidth, height: lastFrameHeight)
            isRecording = true
        }
    }

    public func setCustomBackground(_ image: UIImage?) {
        beautyEngine?.setCustomBackgroundImage(image)
        hasCustomBackground = (image != nil)
    }

    public func togglePauseRecording() {
        guard isRecording else { return }
        isPaused.toggle()
        recorder.setPaused(isPaused)
    }

    public func capturePhoto() {
        shouldCaptureStill = true
    }

    public func setZoom(_ factor: CGFloat) {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.videoInput?.device else { return }
            let minZ = device.minAvailableVideoZoomFactor
            let maxZ = min(5.0, device.maxAvailableVideoZoomFactor)
            let clamped = max(minZ, min(maxZ, factor))
            do {
                try device.lockForConfiguration()
                device.videoZoomFactor = clamped
                device.unlockForConfiguration()
                DispatchQueue.main.async {
                    self.zoomFactor = clamped
                }
            } catch {
                // Ignore lock errors
            }
        }
    }

    private func configureSession(front: Bool) {
        session.beginConfiguration()
        session.sessionPreset = .hd1920x1080

        if let existing = videoInput {
            session.removeInput(existing)
        }

        let position: AVCaptureDevice.Position = front ? .front : .back
        var activeDevice: AVCaptureDevice?
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
           let input = try? AVCaptureDeviceInput(device: device),
           session.canAddInput(input) {
            session.addInput(input)
            videoInput = input
            activeDevice = device
        }

        if session.inputs.compactMap({ $0 as? AVCaptureDeviceInput }).allSatisfy({ !$0.device.hasMediaType(.audio) }),
           let mic = AVCaptureDevice.default(for: .audio),
           let micInput = try? AVCaptureDeviceInput(device: mic),
           session.canAddInput(micInput) {
            session.addInput(micInput)
        }

        if !session.outputs.contains(videoOutput) {
            videoOutput.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(self, queue: DispatchQueue(label: "com.facecraft.ai.video.output"))
            if session.canAddOutput(videoOutput) {
                session.addOutput(videoOutput)
            }
        }

        if !session.outputs.contains(audioOutput) {
            audioOutput.setSampleBufferDelegate(self, queue: DispatchQueue(label: "com.facecraft.ai.audio.output"))
            if session.canAddOutput(audioOutput) {
                session.addOutput(audioOutput)
            }
        }

        if let connection = videoOutput.connection(with: .video) {
            if connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
            connection.isVideoMirrored = front
        }

        session.commitConfiguration()

        if let device = activeDevice {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
                self.rotationCoordinator = coordinator
                self.applyRotationAngle(coordinator.videoRotationAngleForHorizonLevelPreview)
                self.rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { [weak self] coord, _ in
                    self?.applyRotationAngle(coord.videoRotationAngleForHorizonLevelPreview)
                }
            }
        }
    }

    private func applyRotationAngle(_ angle: CGFloat) {
        sessionQueue.async { [weak self] in
            guard let self, let connection = self.videoOutput.connection(with: .video) else { return }
            if connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
        }
    }
}

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    public func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        if output === audioOutput {
            if isRecording {
                recorder.appendAudioSample(sampleBuffer)
            }
            return
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let engine = beautyEngine else {
            return
        }

        lastFrameWidth = CVPixelBufferGetWidth(pixelBuffer)
        lastFrameHeight = CVPixelBufferGetHeight(pixelBuffer)

        let needsMask = settings.dslrBokeh > 1 || settings.bgClean > 1 || hasCustomBackground
        let tracked = faceTracker.track(pixelBuffer: pixelBuffer, needsPersonMask: needsMask)
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        guard let processed = engine.process(
            pixelBuffer: pixelBuffer,
            face: tracked.face,
            personMask: tracked.personMask,
            settings: settings,
            showOriginal: showOriginal
        ) else {
            return
        }

        if isRecording {
            recorder.appendVideoFrame(processed.pixelBuffer, presentationTime: pts)
        }

        if shouldCaptureStill {
            shouldCaptureStill = false
            let ciImage = CIImage(cvPixelBuffer: processed.pixelBuffer)
            if let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent),
               let jpegData = UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.95) {
                PHPhotoLibrary.shared().performChanges {
                    let req = PHAssetCreationRequest.forAsset()
                    req.addResource(with: .photo, data: jpegData, options: nil)
                } completionHandler: { [weak self] success, error in
                    DispatchQueue.main.async {
                        self?.statusMessage = success ? "Photo saved to Photos" : "Photo failed: \(error?.localizedDescription ?? "Unknown")"
                    }
                }
            }
        }

        let confidence = tracked.face.confidence
        onProcessedTexture?(processed.texture)

        DispatchQueue.main.async { [weak self] in
            self?.trackingConfidence = confidence
        }
    }
}
