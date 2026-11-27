import CoreVideo
import Foundation
import Metal
import simd

struct BeautyUniforms {
    var faceBox: SIMD4<Float>
    var leftEye: SIMD2<Float>
    var rightEye: SIMD2<Float>
    var mouthCenter: SIMD2<Float>
    var mouthSize: SIMD2<Float>
    var faceCenter: SIMD2<Float>
    var eyeRadius: Float
    var confidence: Float
    var skinSmooth: Float
    var skinGlow: Float
    var faceSlim: Float
    var jawline: Float
    var eyeSize: Float
    var eyeBrightness: Float
    var teethWhitening: Float
    var showOriginal: Float
}

public final class BeautyEngine: @unchecked Sendable {
    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue
    private let pipelineState: MTLComputePipelineState
    private var textureCache: CVMetalTextureCache?
    private var outputPool: CVPixelBufferPool?
    private var poolWidth = 0
    private var poolHeight = 0

    public init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let commandQueue = device.makeCommandQueue() else {
            return nil
        }
        self.device = device
        self.commandQueue = commandQueue

        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &textureCache)

        do {
            let library = try device.makeLibrary(source: Self.metalShaderSource, options: nil)
            guard let function = library.makeFunction(name: "facecraftBeautyKernel") else {
                return nil
            }
            self.pipelineState = try device.makeComputePipelineState(function: function)
        } catch {
            return nil
        }
    }

    public func process(
        pixelBuffer: CVPixelBuffer,
        face: TrackedFace,
        settings: BeautySettings,
        showOriginal: Bool
    ) -> (pixelBuffer: CVPixelBuffer, texture: MTLTexture)? {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)

        guard let inputTexture = makeTexture(from: pixelBuffer, width: width, height: height),
              let outBuffer = makeOutputPixelBuffer(width: width, height: height),
              let outputTexture = makeTexture(from: outBuffer, width: width, height: height),
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            return nil
        }

        var uniforms = BeautyUniforms(
            faceBox: face.boundingBox,
            leftEye: face.leftEyeCenter,
            rightEye: face.rightEyeCenter,
            mouthCenter: face.mouthCenter,
            mouthSize: face.mouthSize,
            faceCenter: face.faceCenter,
            eyeRadius: face.eyeRadius,
            confidence: face.confidence,
            skinSmooth: settings.skinSmooth / 100.0,
            skinGlow: settings.skinGlow / 100.0,
            faceSlim: settings.faceSlim / 100.0,
            jawline: settings.jawline / 100.0,
            eyeSize: settings.eyeSize / 100.0,
            eyeBrightness: settings.eyeBrightness / 100.0,
            teethWhitening: settings.teethWhitening / 100.0,
            showOriginal: showOriginal ? 1.0 : 0.0
        )

        encoder.setComputePipelineState(pipelineState)
        encoder.setTexture(inputTexture, index: 0)
        encoder.setTexture(outputTexture, index: 1)
        encoder.setBytes(&uniforms, length: MemoryLayout<BeautyUniforms>.stride, index: 0)

        let threadgroupSize = MTLSize(width: 16, height: 16, depth: 1)
        let threadgroups = MTLSize(
            width: (width + threadgroupSize.width - 1) / threadgroupSize.width,
            height: (height + threadgroupSize.height - 1) / threadgroupSize.height,
            depth: 1
        )
        encoder.dispatchThreadgroups(threadgroups, threadsPerThreadgroup: threadgroupSize)
        encoder.endEncoding()

        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()

        return (outBuffer, outputTexture)
    }

    private func makeTexture(from pixelBuffer: CVPixelBuffer, width: Int, height: Int) -> MTLTexture? {
        guard let cache = textureCache else { return nil }
        var cvTexture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            cache,
            pixelBuffer,
            nil,
            .bgra8Unorm,
            width,
            height,
            0,
            &cvTexture
        )
        guard status == kCVReturnSuccess, let cvTexture else { return nil }
        return CVMetalTextureGetTexture(cvTexture)
    }

    private func makeOutputPixelBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        if outputPool == nil || poolWidth != width || poolHeight != height {
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferMetalCompatibilityKey as String: true,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ]
            CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &outputPool)
            poolWidth = width
            poolHeight = height
        }
        var buffer: CVPixelBuffer?
        if let pool = outputPool {
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
        }
        return buffer
    }

    private static let metalShaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct BeautyUniforms {
        float4 faceBox;
        float2 leftEye;
        float2 rightEye;
        float2 mouthCenter;
        float2 mouthSize;
        float2 faceCenter;
        float eyeRadius;
        float confidence;
        float skinSmooth;
        float skinGlow;
        float faceSlim;
        float jawline;
        float eyeSize;
        float eyeBrightness;
        float teethWhitening;
        float showOriginal;
    };

    inline float2 warpEye(float2 uv, float2 center, float radius, float amount) {
        if (amount <= 0.001 || radius <= 0.001) return uv;
        float2 delta = uv - center;
        float dist = length(delta);
        if (dist < radius) {
            float norm = dist / radius;
            float scale = 1.0 - amount * 0.28 * (1.0 - norm * norm);
            return center + delta * scale;
        }
        return uv;
    }

    inline float2 warpFaceSlim(float2 uv, float4 box, float2 center, float slim, float jaw) {
        if ((slim <= 0.001 && jaw <= 0.001) || box.z <= 0.001) return uv;
        float2 rel = (uv - center) / max(box.zw * 0.55, float2(0.001));
        float r2 = dot(rel, rel);
        if (r2 < 1.0 && uv.y > box.y + box.w * 0.25) {
            float falloff = (1.0 - r2);
            float lowerWeight = clamp((uv.y - (box.y + box.w * 0.35)) / max(box.w * 0.65, 0.01), 0.0, 1.0);
            float pull = (slim * 0.12 + jaw * 0.08 * lowerWeight) * falloff;
            uv.x += (center.x - uv.x) * -pull;
        }
        return uv;
    }

    kernel void facecraftBeautyKernel(
        texture2d<float, access::sample> inTex [[texture(0)]],
        texture2d<float, access::write> outTex [[texture(1)]],
        constant BeautyUniforms& u [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        uint w = outTex.get_width();
        uint h = outTex.get_height();
        if (gid.x >= w || gid.y >= h) return;

        constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
        float2 uv = (float2(gid) + 0.5) / float2(w, h);

        if (u.showOriginal > 0.5 || u.confidence < 0.05) {
            outTex.write(inTex.sample(s, uv), gid);
            return;
        }

        float conf = clamp(u.confidence, 0.0, 1.0);

        // 1. Geometric warps (face slimming, jawline, eye enlargement)
        float2 warpedUV = warpFaceSlim(uv, u.faceBox, u.faceCenter, u.faceSlim * conf, u.jawline * conf);
        warpedUV = warpEye(warpedUV, u.leftEye, u.eyeRadius * 1.35, u.eyeSize * conf);
        warpedUV = warpEye(warpedUV, u.rightEye, u.eyeRadius * 1.35, u.eyeSize * conf);

        float4 baseColor = inTex.sample(s, warpedUV);

        // 2. Face & feature masks
        float2 faceNorm = (warpedUV - u.faceCenter) / max(u.faceBox.zw * 0.5, float2(0.001));
        float faceMask = smoothstep(1.15, 0.65, length(faceNorm));

        float leftEyeMask = smoothstep(u.eyeRadius * 1.1, u.eyeRadius * 0.25, distance(warpedUV, u.leftEye));
        float rightEyeMask = smoothstep(u.eyeRadius * 1.1, u.eyeRadius * 0.25, distance(warpedUV, u.rightEye));
        float eyeMask = clamp(leftEyeMask + rightEyeMask, 0.0, 1.0);

        float2 mouthNorm = (warpedUV - u.mouthCenter) / max(u.mouthSize * 0.55, float2(0.001));
        float mouthMask = smoothstep(1.1, 0.4, length(mouthNorm));

        float skinMask = clamp(faceMask * (1.0 - eyeMask) * (1.0 - mouthMask), 0.0, 1.0);

        // 3. Edge-preserving bilateral-like skin smoothing
        float smoothAmt = u.skinSmooth * conf * skinMask;
        float3 result = baseColor.rgb;
        if (smoothAmt > 0.01) {
            float2 texel = float2(2.0 / float(w), 2.0 / float(h));
            float3 sum = baseColor.rgb;
            float weightSum = 1.0;
            const float2 offsets[8] = {
                float2(-1, -1), float2(0, -1), float2(1, -1),
                float2(-1,  0),                float2(1,  0),
                float2(-1,  1), float2(0,  1), float2(1,  1)
            };
            for (int i = 0; i < 8; i++) {
                float3 sampleCol = inTex.sample(s, warpedUV + offsets[i] * texel).rgb;
                float diff = length(sampleCol - baseColor.rgb);
                float weight = exp(-diff * diff * 28.0);
                sum += sampleCol * weight;
                weightSum += weight;
            }
            float3 smoothed = sum / weightSum;
            result = mix(result, smoothed, smoothAmt * 0.85);
        }

        // 4. Skin glow
        if (u.skinGlow > 0.01) {
            float glowAmt = u.skinGlow * conf * skinMask * 0.14;
            result = clamp(result + glowAmt * (1.0 - result * 0.35), 0.0, 1.0);
        }

        // 5. Eye brightness
        if (u.eyeBrightness > 0.01) {
            float eyeBoost = u.eyeBrightness * conf * eyeMask * 0.22;
            result = clamp(result * (1.0 + eyeBoost), 0.0, 1.0);
        }

        // 6. Teeth whitening (targets bright/yellowish pixels inside mouth mask)
        if (u.teethWhitening > 0.01 && mouthMask > 0.05) {
            float luma = dot(result, float3(0.299, 0.587, 0.114));
            float toothMask = smoothstep(0.45, 0.72, luma) * mouthMask;
            float whiteAmt = u.teethWhitening * conf * toothMask;
            float3 whitened = mix(result, float3(min(1.0, luma + 0.12)), 0.65);
            result = mix(result, whitened, whiteAmt);
        }

        outTex.write(float4(result, baseColor.a), gid);
    }
    """
}
