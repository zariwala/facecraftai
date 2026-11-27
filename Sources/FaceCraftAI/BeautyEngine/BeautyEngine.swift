import CoreVideo
import Foundation
import Metal
import MetalKit
import simd
import UIKit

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
    var filterIndex: Float
    var dslrBokeh: Float
    var bgClean: Float
    var eyeContact: Float
    var hasPersonMask: Float
    var hasCustomBG: Float
    var watermarkEnabled: Float
    var hasWatermark: Float
}

public final class BeautyEngine: @unchecked Sendable {
    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue
    private let pipelineState: MTLComputePipelineState
    private var textureCache: CVMetalTextureCache?
    private var outputPool: CVPixelBufferPool?
    private var customBGTexture: MTLTexture?
    private var watermarkTexture: MTLTexture?
    private var poolWidth = 0
    private var poolHeight = 0

    public func setCustomBackgroundImage(_ image: UIImage?) {
        guard let cgImage = image?.cgImage else {
            customBGTexture = nil
            return
        }
        let loader = MTKTextureLoader(device: device)
        customBGTexture = try? loader.newTexture(
            cgImage: cgImage,
            options: [.SRGB: false]
        )
    }

    public var hasCustomBackground: Bool {
        customBGTexture != nil
    }

    public init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let commandQueue = device.makeCommandQueue() else {
            return nil
        }
        self.device = device
        self.commandQueue = commandQueue

        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &textureCache)

        if let wmURL = Bundle.main.url(forResource: "Watermark", withExtension: "png") {
            let loader = MTKTextureLoader(device: device)
            watermarkTexture = try? loader.newTexture(
                URL: wmURL,
                options: [.SRGB: false]
            )
        }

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
        personMask: CVPixelBuffer?,
        settings: BeautySettings,
        showOriginal: Bool
    ) -> (pixelBuffer: CVPixelBuffer, texture: MTLTexture)? {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)

        guard let inputTexture = makeTexture(from: pixelBuffer, width: width, height: height, format: .bgra8Unorm),
              let outBuffer = makeOutputPixelBuffer(width: width, height: height),
              let outputTexture = makeTexture(from: outBuffer, width: width, height: height, format: .bgra8Unorm),
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            return nil
        }

        let maskTexture: MTLTexture? = personMask.flatMap { maskBuf in
            makeTexture(
                from: maskBuf,
                width: CVPixelBufferGetWidth(maskBuf),
                height: CVPixelBufferGetHeight(maskBuf),
                format: .r8Unorm
            )
        }

        let filterIdx = Float(BeautySettings.availableFilters.firstIndex(of: settings.colorFilter) ?? 0)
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
            showOriginal: showOriginal ? 1.0 : 0.0,
            filterIndex: filterIdx,
            dslrBokeh: settings.dslrBokeh / 100.0,
            bgClean: settings.bgClean / 100.0,
            eyeContact: settings.eyeContact ? 1.0 : 0.0,
            hasPersonMask: maskTexture != nil ? 1.0 : 0.0,
            hasCustomBG: customBGTexture != nil ? 1.0 : 0.0,
            watermarkEnabled: settings.watermarkEnabled ? 1.0 : 0.0,
            hasWatermark: watermarkTexture != nil ? 1.0 : 0.0
        )

        encoder.setComputePipelineState(pipelineState)
        encoder.setTexture(inputTexture, index: 0)
        encoder.setTexture(outputTexture, index: 1)
        encoder.setTexture(maskTexture ?? inputTexture, index: 2)
        encoder.setTexture(customBGTexture ?? inputTexture, index: 3)
        encoder.setTexture(watermarkTexture ?? inputTexture, index: 4)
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

    private func makeTexture(from pixelBuffer: CVPixelBuffer, width: Int, height: Int, format: MTLPixelFormat) -> MTLTexture? {
        guard let cache = textureCache else { return nil }
        var cvTexture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            cache,
            pixelBuffer,
            nil,
            format,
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
        float filterIndex;
        float dslrBokeh;
        float bgClean;
        float eyeContact;
        float hasPersonMask;
        float hasCustomBG;
        float watermarkEnabled;
        float hasWatermark;
    };

    inline float3 applyColorFilter(float3 c, float filterIdx) {
        int idx = int(filterIdx + 0.5);
        if (idx == 1) { // Studio Matte (matches dark studio portrait reference)
            float luma = dot(c, float3(0.299, 0.587, 0.114));
            float3 liftedBlacks = max(c, float3(0.04));
            float3 warmSkin = float3(0.04, 0.015, -0.01) * smoothstep(0.25, 0.80, luma);
            c = clamp((liftedBlacks - 0.5) * 1.16 + 0.50 + warmSkin, 0.0, 1.0);
        } else if (idx == 2) { // Candlelight (matches warm amber/obsidian reference grade)
            float luma = dot(c, float3(0.299, 0.587, 0.114));
            float3 deepShadows = float3(0.03, 0.01, -0.02) * (1.0 - luma);
            float3 warmAmber = float3(0.12, 0.045, -0.06) * smoothstep(0.25, 0.85, luma);
            c = clamp((c - 0.48) * 1.24 + 0.46 + deepShadows + warmAmber, 0.0, 1.0);
        } else if (idx == 3) { // Neon Studio (cobalt blue backdrop + magenta rim)
            float luma = dot(c, float3(0.299, 0.587, 0.114));
            c = clamp(c * float3(0.98, 0.96, 1.15) + float3(0.05, -0.01, 0.08) * smoothstep(0.4, 0.9, luma), 0.0, 1.0);
        } else if (idx == 4) { // Filmy 35mm
            float luma = dot(c, float3(0.299, 0.587, 0.114));
            c = clamp((c - 0.5) * 1.20 + 0.50 + float3(0.04, 0.01, -0.03) * luma, 0.0, 1.0);
        } else if (idx == 5) { // Studio Pro
            c = clamp((c - 0.5) * 1.15 + 0.52 * float3(1.02, 1.01, 1.0), 0.0, 1.0);
        } else if (idx == 6) { // Soft Warm
            c = clamp(c * float3(1.06, 1.02, 0.94) + float3(0.02, 0.01, 0.0), 0.0, 1.0);
        } else if (idx == 7) { // Cinematic
            float luma = dot(c, float3(0.299, 0.587, 0.114));
            float3 shadows = float3(0.0, 0.05, 0.09) * (1.0 - luma);
            float3 highlights = float3(0.08, 0.03, -0.04) * luma;
            c = clamp((c - 0.5) * 1.15 + 0.5 + shadows + highlights, 0.0, 1.0);
        } else if (idx == 8) { // Golden Hour
            c = clamp(c * float3(1.10, 1.03, 0.88) + float3(0.03, 0.015, 0.0), 0.0, 1.0);
        } else if (idx == 9) { // Rosy Glow
            c = clamp(c * float3(1.07, 0.98, 1.02) + float3(0.02, 0.0, 0.01), 0.0, 1.0);
        } else if (idx == 10) { // Crisp Studio
            c = clamp((c - 0.5) * 1.18 + 0.51, 0.0, 1.0);
        } else if (idx == 11) { // Noir B&W
            float luma = dot(c, float3(0.299, 0.587, 0.114));
            float bw = clamp((luma - 0.5) * 1.22 + 0.5, 0.0, 1.0);
            c = float3(bw);
        }
        return c;
    }

    inline float2 warpEye(float2 uv, float2 center, float radius, float amount) {
        if (amount <= 0.001 || radius <= 0.001) return uv;
        float2 delta = uv - center;
        float dist = length(delta);
        if (dist < radius) {
            float norm = dist / radius;
            float scale = 1.0 - amount * 0.42 * (1.0 - norm * norm);
            return center + delta * scale;
        }
        return uv;
    }

    inline float2 warpFaceSlim(float2 uv, float4 box, float2 center, float slim, float jaw) {
        if ((slim <= 0.001 && jaw <= 0.001) || box.z <= 0.001) return uv;
        float2 rel = (uv - center) / max(box.zw * 0.65, float2(0.001));
        float r2 = dot(rel, rel);
        if (r2 < 1.0 && uv.y > box.y + box.w * 0.20) {
            float falloff = (1.0 - r2);
            float lowerWeight = clamp((uv.y - (box.y + box.w * 0.35)) / max(box.w * 0.65, 0.01), 0.0, 1.0);
            float pull = (slim * 0.24 + jaw * 0.18 * lowerWeight) * falloff;
            uv.x += (center.x - uv.x) * -pull;
        }
        return uv;
    }

    kernel void facecraftBeautyKernel(
        texture2d<float, access::sample> inTex [[texture(0)]],
        texture2d<float, access::write> outTex [[texture(1)]],
        texture2d<float, access::sample> personMaskTex [[texture(2)]],
        texture2d<float, access::sample> customBGTex [[texture(3)]],
        texture2d<float, access::sample> watermarkTex [[texture(4)]],
        constant BeautyUniforms& u [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        uint w = outTex.get_width();
        uint h = outTex.get_height();
        if (gid.x >= w || gid.y >= h) return;

        constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
        float2 uv = (float2(gid) + 0.5) / float2(w, h);

        if (u.showOriginal > 0.5) {
            outTex.write(inTex.sample(s, uv), gid);
            return;
        }

        if (u.confidence < 0.05) {
            float4 rawCol = inTex.sample(s, uv);
            outTex.write(float4(applyColorFilter(rawCol.rgb, u.filterIndex), rawCol.a), gid);
            return;
        }

        float conf = clamp(u.confidence, 0.0, 1.0);

        // 1. Geometric warps (face slimming, jawline, eye enlargement)
        float2 warpedUV = warpFaceSlim(uv, u.faceBox, u.faceCenter, u.faceSlim * conf, u.jawline * conf);
        warpedUV = warpEye(warpedUV, u.leftEye, u.eyeRadius * 1.5, u.eyeSize * conf);
        warpedUV = warpEye(warpedUV, u.rightEye, u.eyeRadius * 1.5, u.eyeSize * conf);

        float4 baseColor = inTex.sample(s, warpedUV);

        // 2. Face & feature masks
        float2 faceNorm = (warpedUV - u.faceCenter) / max(u.faceBox.zw * 0.55, float2(0.001));
        float faceMask = smoothstep(1.25, 0.55, length(faceNorm));

        float leftEyeMask = smoothstep(u.eyeRadius * 1.15, u.eyeRadius * 0.2, distance(warpedUV, u.leftEye));
        float rightEyeMask = smoothstep(u.eyeRadius * 1.15, u.eyeRadius * 0.2, distance(warpedUV, u.rightEye));
        float eyeMask = clamp(leftEyeMask + rightEyeMask, 0.0, 1.0);

        float2 mouthNorm = (warpedUV - u.mouthCenter) / max(u.mouthSize * 0.6, float2(0.001));
        float mouthMask = smoothstep(1.15, 0.35, length(mouthNorm));

        float skinMask = clamp(faceMask * (1.0 - eyeMask) * (1.0 - mouthMask), 0.0, 1.0);

        // 3. Multi-ring edge-preserving bilateral skin smoothing
        float smoothAmt = u.skinSmooth * conf * skinMask;
        float3 result = baseColor.rgb;
        if (smoothAmt > 0.01) {
            float2 texel1 = float2(3.5 / float(w), 3.5 / float(h));
            float2 texel2 = float2(7.5 / float(w), 7.5 / float(h));
            float3 sum = baseColor.rgb;
            float weightSum = 1.0;
            const float2 offsets[8] = {
                float2(-1, -1), float2(0, -1), float2(1, -1),
                float2(-1,  0),                float2(1,  0),
                float2(-1,  1), float2(0,  1), float2(1,  1)
            };
            for (int i = 0; i < 8; i++) {
                float3 s1 = inTex.sample(s, warpedUV + offsets[i] * texel1).rgb;
                float d1 = length(s1 - baseColor.rgb);
                float w1 = exp(-d1 * d1 * 12.0);
                sum += s1 * w1;
                weightSum += w1;

                float3 s2 = inTex.sample(s, warpedUV + offsets[i] * texel2).rgb;
                float d2 = length(s2 - baseColor.rgb);
                float w2 = exp(-d2 * d2 * 10.0) * 0.7;
                sum += s2 * w2;
                weightSum += w2;
            }
            float3 smoothed = sum / weightSum;
            float3 highFreqDetail = (baseColor.rgb - smoothed) * 0.22;
            result = clamp(mix(result, smoothed, smoothAmt * 0.88) + highFreqDetail * smoothAmt, 0.0, 1.0);
        }

        // 4. Face glow (radiant brightening + soft warm lift)
        if (u.skinGlow > 0.01) {
            float glowAmt = u.skinGlow * conf * skinMask * 0.30;
            float3 warmLift = float3(1.04, 1.01, 0.98);
            result = clamp(result + glowAmt * warmLift * (1.0 - result * 0.25), 0.0, 1.0);
        }

        // 5. Eye brightness & Eye-Contact catchlight
        if (u.eyeBrightness > 0.01 || u.eyeContact > 0.5) {
            float eyeBoost = u.eyeBrightness * conf * eyeMask * 0.45;
            result = clamp(result * (1.0 + eyeBoost), 0.0, 1.0);
            if (u.eyeContact > 0.5) {
                float leftIris = smoothstep(u.eyeRadius * 0.52, u.eyeRadius * 0.08, distance(warpedUV, u.leftEye));
                float rightIris = smoothstep(u.eyeRadius * 0.52, u.eyeRadius * 0.08, distance(warpedUV, u.rightEye));
                float irisMask = clamp(leftIris + rightIris, 0.0, 1.0) * conf;
                result = clamp(result + irisMask * 0.08, 0.0, 1.0);
            }
        }

        // 6. Teeth whitening & surface smoothing (removes yellow tone & evens tooth surface)
        if (u.teethWhitening > 0.01 && mouthMask > 0.05) {
            float luma = dot(result, float3(0.299, 0.587, 0.114));
            float sat = max(result.r, max(result.g, result.b)) - min(result.r, min(result.g, result.b));
            float redBias = max(0.0, result.r - result.g);
            float toothMask = smoothstep(0.26, 0.52, luma) * (1.0 - smoothstep(0.42, 0.70, sat)) * (1.0 - smoothstep(0.12, 0.28, redBias)) * mouthMask;
            float whiteAmt = u.teethWhitening * conf * toothMask;
            float2 toothStep = float2(2.0 / float(w), 2.0 / float(h));
            float3 toothAvg = (
                inTex.sample(s, warpedUV + float2(-toothStep.x, 0)).rgb +
                inTex.sample(s, warpedUV + float2(toothStep.x, 0)).rgb +
                result
            ) / 3.0;
            float avgLuma = dot(toothAvg, float3(0.299, 0.587, 0.114));
            float3 neutralWhite = float3(min(1.0, avgLuma + 0.28), min(1.0, avgLuma + 0.28), min(1.0, avgLuma + 0.30));
            float3 whitened = mix(toothAvg, neutralWhite, 0.90);
            result = mix(result, whitened, whiteAmt);
        }

        // 7. DSLR shallow depth-of-field background bokeh & custom studio/location background replacement
        if (u.dslrBokeh > 0.01 || u.bgClean > 0.01 || u.hasCustomBG > 0.5) {
            float bgFactor = 0.0;
            if (u.hasPersonMask > 0.5) {
                float2 mTexel = float2(1.5 / float(w), 1.5 / float(h));
                float personVal = (
                    personMaskTex.sample(s, warpedUV).r * 2.0 +
                    personMaskTex.sample(s, warpedUV + float2(mTexel.x, 0)).r +
                    personMaskTex.sample(s, warpedUV - float2(mTexel.x, 0)).r +
                    personMaskTex.sample(s, warpedUV + float2(0, mTexel.y)).r +
                    personMaskTex.sample(s, warpedUV - float2(0, mTexel.y)).r
                ) / 6.0;
                bgFactor = 1.0 - smoothstep(0.32, 0.78, personVal);
            } else {
                float2 subjectDist = (warpedUV - u.faceCenter) / max(u.faceBox.zw * float2(1.05, 1.45), float2(0.18, 0.28));
                bgFactor = smoothstep(0.75, 1.55, length(subjectDist)) * conf;
            }

            if (u.hasCustomBG > 0.5) {
                float3 bgCol = customBGTex.sample(s, uv).rgb;
                if (u.dslrBokeh > 0.01) {
                    float2 bStep = float2(6.0 / float(w), 6.0 / float(h)) * u.dslrBokeh;
                    bgCol = (
                        bgCol +
                        customBGTex.sample(s, uv + float2(-bStep.x, 0)).rgb +
                        customBGTex.sample(s, uv + float2(bStep.x, 0)).rgb +
                        customBGTex.sample(s, uv + float2(0, -bStep.y)).rgb +
                        customBGTex.sample(s, uv + float2(0, bStep.y)).rgb
                    ) / 5.0;
                }
                // Subtle drop shadow + ambient edge-light match so person blends naturally into custom background
                if (u.hasPersonMask > 0.5) {
                    float shadowMask = personMaskTex.sample(s, warpedUV - float2(0.012, -0.008)).r;
                    float dropShadow = clamp(shadowMask * bgFactor, 0.0, 1.0);
                    bgCol *= (1.0 - dropShadow * 0.42);
                }
                float edgeBand = smoothstep(0.05, 0.45, bgFactor) * (1.0 - smoothstep(0.55, 0.95, bgFactor));
                result = mix(result, bgCol, edgeBand * 0.18);
                result = mix(result, bgCol, clamp(bgFactor, 0.0, 1.0));
            } else {
                if (bgFactor > 0.02 && u.dslrBokeh > 0.01) {
                    float blurWeight = bgFactor * u.dslrBokeh;
                    float2 bStep = float2(10.0 / float(w), 10.0 / float(h)) * blurWeight;
                    float3 bokehSum = result;
                    const float2 bOffsets[8] = {
                        float2(-1, -1), float2(0, -1.2), float2(1, -1),
                        float2(-1.2, 0),                 float2(1.2, 0),
                        float2(-1,  1), float2(0,  1.2), float2(1,  1)
                    };
                    for (int i = 0; i < 8; i++) {
                        bokehSum += inTex.sample(s, warpedUV + bOffsets[i] * bStep).rgb;
                    }
                    result = mix(result, bokehSum / 9.0, clamp(blurWeight * 0.92, 0.0, 1.0));
                }

                if (bgFactor > 0.02 && u.bgClean > 0.01) {
                    float3 studioBackdrop = (int(u.filterIndex + 0.5) == 3)
                        ? float3(0.05, 0.14, 0.36)
                        : float3(0.06, 0.06, 0.08);
                    result = mix(result, studioBackdrop, clamp(bgFactor * u.bgClean, 0.0, 1.0));
                }
            }
        }

        result = applyColorFilter(result, u.filterIndex);

        if (u.watermarkEnabled > 0.5 && u.hasWatermark > 0.5) {
            float wmW = 0.14;
            float wmAspect = float(watermarkTex.get_height()) / max(1.0, float(watermarkTex.get_width()));
            float wmH = wmW * wmAspect * (float(w) / max(1.0, float(h)));
            float2 wmOrigin = float2(1.0 - wmW - 0.035, 1.0 - wmH - 0.045);
            if (uv.x >= wmOrigin.x && uv.x <= wmOrigin.x + wmW && uv.y >= wmOrigin.y && uv.y <= wmOrigin.y + wmH) {
                float2 wmUV = (uv - wmOrigin) / float2(wmW, wmH);
                float4 wmSample = watermarkTex.sample(s, wmUV);
                result = mix(result, wmSample.rgb, wmSample.a * 0.55);
            }
        }

        outTex.write(float4(result, baseColor.a), gid);
    }
    """
}
