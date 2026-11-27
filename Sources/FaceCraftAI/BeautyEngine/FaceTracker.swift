import CoreVideo
import Foundation
import simd
import Vision

public struct TrackedFace: Sendable {
    public var confidence: Float
    public var boundingBox: SIMD4<Float> // x, y, width, height in normalized UV (top-left origin)
    public var leftEyeCenter: SIMD2<Float>
    public var rightEyeCenter: SIMD2<Float>
    public var eyeRadius: Float
    public var mouthCenter: SIMD2<Float>
    public var mouthSize: SIMD2<Float>
    public var faceCenter: SIMD2<Float>

    public static let none = TrackedFace(
        confidence: 0,
        boundingBox: .zero,
        leftEyeCenter: .zero,
        rightEyeCenter: .zero,
        eyeRadius: 0,
        mouthCenter: .zero,
        mouthSize: .zero,
        faceCenter: SIMD2<Float>(0.5, 0.5)
    )
}

public final class FaceTracker: @unchecked Sendable {
    private let sequenceHandler = VNSequenceRequestHandler()
    private var smoothedFace = TrackedFace.none
    private let smoothingAlpha: Float = 0.45

    public init() {}

    public func track(pixelBuffer: CVPixelBuffer) -> TrackedFace {
        let request = VNDetectFaceLandmarksRequest()
        do {
            try sequenceHandler.perform([request], on: pixelBuffer, orientation: .up)
        } catch {
            return fadeOut()
        }

        guard let observation = request.results?.first,
              let landmarks = observation.landmarks else {
            return fadeOut()
        }

        let box = observation.boundingBox
        // Vision uses bottom-left origin; Metal textures use top-left origin.
        let topLeftY = Float(1.0 - box.origin.y - box.size.height)
        let normBox = SIMD4<Float>(
            Float(box.origin.x),
            topLeftY,
            Float(box.size.width),
            Float(box.size.height)
        )

        let leftEye = centroid(of: landmarks.leftEye, in: box)
            ?? SIMD2<Float>(normBox.x + normBox.z * 0.34, normBox.y + normBox.w * 0.38)
        let rightEye = centroid(of: landmarks.rightEye, in: box)
            ?? SIMD2<Float>(normBox.x + normBox.z * 0.66, normBox.y + normBox.w * 0.38)
        let mouth = centroid(of: landmarks.innerLips ?? landmarks.outerLips, in: box)
            ?? SIMD2<Float>(normBox.x + normBox.z * 0.50, normBox.y + normBox.w * 0.74)

        let target = TrackedFace(
            confidence: min(1.0, max(0.0, observation.confidence)),
            boundingBox: normBox,
            leftEyeCenter: leftEye,
            rightEyeCenter: rightEye,
            eyeRadius: max(0.025, normBox.z * 0.12),
            mouthCenter: mouth,
            mouthSize: SIMD2<Float>(max(0.04, normBox.z * 0.28), max(0.02, normBox.w * 0.12)),
            faceCenter: SIMD2<Float>(normBox.x + normBox.z * 0.5, normBox.y + normBox.w * 0.5)
        )

        if smoothedFace.confidence < 0.05 {
            smoothedFace = target
        } else {
            smoothedFace = lerp(smoothedFace, target, t: smoothingAlpha)
        }
        return smoothedFace
    }

    private func fadeOut() -> TrackedFace {
        smoothedFace.confidence *= 0.75
        if smoothedFace.confidence < 0.02 {
            smoothedFace = .none
        }
        return smoothedFace
    }

    private func centroid(of region: VNFaceLandmarkRegion2D?, in box: CGRect) -> SIMD2<Float>? {
        guard let points = region?.normalizedPoints, !points.isEmpty else { return nil }
        var sumX: CGFloat = 0
        var sumY: CGFloat = 0
        for pt in points {
            sumX += pt.x
            sumY += pt.y
        }
        let avgX = sumX / CGFloat(points.count)
        let avgY = sumY / CGFloat(points.count)
        let globalX = Float(box.origin.x + avgX * box.size.width)
        let globalY = Float(1.0 - (box.origin.y + avgY * box.size.height))
        return SIMD2<Float>(globalX, globalY)
    }

    private func lerp(_ a: TrackedFace, _ b: TrackedFace, t: Float) -> TrackedFace {
        TrackedFace(
            confidence: simd_mix(a.confidence, b.confidence, t),
            boundingBox: simd_mix(a.boundingBox, b.boundingBox, SIMD4<Float>(repeating: t)),
            leftEyeCenter: simd_mix(a.leftEyeCenter, b.leftEyeCenter, SIMD2<Float>(repeating: t)),
            rightEyeCenter: simd_mix(a.rightEyeCenter, b.rightEyeCenter, SIMD2<Float>(repeating: t)),
            eyeRadius: simd_mix(a.eyeRadius, b.eyeRadius, t),
            mouthCenter: simd_mix(a.mouthCenter, b.mouthCenter, SIMD2<Float>(repeating: t)),
            mouthSize: simd_mix(a.mouthSize, b.mouthSize, SIMD2<Float>(repeating: t)),
            faceCenter: simd_mix(a.faceCenter, b.faceCenter, SIMD2<Float>(repeating: t))
        )
    }
}
