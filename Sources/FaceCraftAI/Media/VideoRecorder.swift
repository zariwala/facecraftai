import AVFoundation
import CoreVideo
import Foundation
import Photos

public final class VideoRecorder: @unchecked Sendable {
    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var outputURL: URL?
    private var isWriting = false
    private var sessionStarted = false
    private let queue = DispatchQueue(label: "com.facecraft.ai.recorder")

    public init() {}

    public func startRecording(width: Int, height: Int, useHEVC: Bool = false) {
        queue.async {
            let fileName = "FaceCraft_\(Int(Date().timeIntervalSince1970)).mp4"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
            try? FileManager.default.removeItem(at: url)

            guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return }

            let codec: AVVideoCodecType = useHEVC ? .hevc : .h264
            let videoSettings: [String: Any] = [
                AVVideoCodecKey: codec,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 10_000_000
                ]
            ]

            let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            vInput.expectsMediaDataInRealTime = true

            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: vInput,
                sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String: width,
                    kCVPixelBufferHeightKey as String: height
                ]
            )

            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 128_000
            ]
            let aInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            aInput.expectsMediaDataInRealTime = true

            if writer.canAdd(vInput) { writer.add(vInput) }
            if writer.canAdd(aInput) { writer.add(aInput) }

            writer.startWriting()

            self.assetWriter = writer
            self.videoInput = vInput
            self.audioInput = aInput
            self.pixelBufferAdaptor = adaptor
            self.outputURL = url
            self.sessionStarted = false
            self.isWriting = true
        }
    }

    public func appendVideoFrame(_ pixelBuffer: CVPixelBuffer, presentationTime: CMTime) {
        queue.async {
            guard self.isWriting,
                  let writer = self.assetWriter,
                  let vInput = self.videoInput,
                  let adaptor = self.pixelBufferAdaptor,
                  writer.status == .writing else {
                return
            }

            if !self.sessionStarted {
                writer.startSession(atSourceTime: presentationTime)
                self.sessionStarted = true
            }

            if vInput.isReadyForMoreMediaData {
                adaptor.append(pixelBuffer, withPresentationTime: presentationTime)
            }
        }
    }

    public func appendAudioSample(_ sampleBuffer: CMSampleBuffer) {
        queue.async {
            guard self.isWriting,
                  self.sessionStarted,
                  let writer = self.assetWriter,
                  let aInput = self.audioInput,
                  writer.status == .writing,
                  aInput.isReadyForMoreMediaData else {
                return
            }
            aInput.append(sampleBuffer)
        }
    }

    public func stopRecording(completion: @escaping @Sendable (Result<URL, Error>) -> Void) {
        queue.async {
            guard self.isWriting, let writer = self.assetWriter, let url = self.outputURL else {
                completion(.failure(NSError(domain: "FaceCraftAI", code: -1, userInfo: [NSLocalizedDescriptionKey: "Not recording"])))
                return
            }

            self.isWriting = false
            self.videoInput?.markAsFinished()
            self.audioInput?.markAsFinished()

            writer.finishWriting {
                if let error = writer.error {
                    completion(.failure(error))
                } else {
                    PHPhotoLibrary.shared().performChanges {
                        PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                    } completionHandler: { _, photoError in
                        if let photoError {
                            completion(.failure(photoError))
                        } else {
                            completion(.success(url))
                        }
                    }
                }
            }
        }
    }
}
