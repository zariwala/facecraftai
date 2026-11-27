import Metal
import MetalKit
import SwiftUI

public struct MetalPreviewView: UIViewRepresentable {
    public let cameraManager: CameraManager

    public init(cameraManager: CameraManager) {
        self.cameraManager = cameraManager
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(device: cameraManager.beautyEngine?.device)
    }

    public func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: cameraManager.beautyEngine?.device)
        view.framebufferOnly = false
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.autoResizeDrawable = true
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.contentMode = .scaleAspectFill
        view.clipsToBounds = true
        view.delegate = context.coordinator

        let coordinator = context.coordinator
        cameraManager.onProcessedTexture = { [weak view] texture in
            coordinator.latestTexture = texture
            DispatchQueue.main.async {
                view?.draw()
            }
        }
        return view
    }

    public func updateUIView(_ uiView: MTKView, context: Context) {}

    public final class Coordinator: NSObject, MTKViewDelegate {
        private let commandQueue: MTLCommandQueue?
        private var ciContext: CIContext?
        var latestTexture: MTLTexture?

        init(device: MTLDevice?) {
            self.commandQueue = device?.makeCommandQueue()
            if let device {
                self.ciContext = CIContext(mtlDevice: device)
            }
        }

        public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        public func draw(in view: MTKView) {
            guard let texture = latestTexture,
                  let drawable = view.currentDrawable,
                  let commandQueue,
                  let commandBuffer = commandQueue.makeCommandBuffer(),
                  let ciContext else {
                return
            }

            let image = CIImage(mtlTexture: texture, options: [.colorSpace: CGColorSpaceCreateDeviceRGB()])?
                .oriented(.downMirrored)
            guard let ciImage = image else { return }

            let drawableSize = view.drawableSize
            guard drawableSize.width > 0, drawableSize.height > 0 else { return }

            let scaleX = drawableSize.width / ciImage.extent.width
            let scaleY = drawableSize.height / ciImage.extent.height
            let scale = max(scaleX, scaleY)
            let scaled = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let offsetX = (scaled.extent.width - drawableSize.width) * 0.5
            let offsetY = (scaled.extent.height - drawableSize.height) * 0.5
            let cropped = scaled.cropped(to: CGRect(x: offsetX, y: offsetY, width: drawableSize.width, height: drawableSize.height))
                .transformed(by: CGAffineTransform(translationX: -offsetX, y: -offsetY))

            let destination = CIRenderDestination(
                width: Int(drawableSize.width),
                height: Int(drawableSize.height),
                pixelFormat: view.colorPixelFormat,
                commandBuffer: commandBuffer,
                mtlTextureProvider: { drawable.texture }
            )

            do {
                try ciContext.startTask(toRender: cropped, to: destination)
                commandBuffer.present(drawable)
                commandBuffer.commit()
            } catch {
                // Skip dropped frame silently
            }
        }
    }
}
