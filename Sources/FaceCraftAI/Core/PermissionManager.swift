import AVFoundation
import Photos

@MainActor
public final class PermissionManager: ObservableObject {
    @Published public private(set) var cameraAuthorized = false
    @Published public private(set) var microphoneAuthorized = false
    @Published public private(set) var photosAuthorized = false

    public init() {
        refreshStatuses()
    }

    public func refreshStatuses() {
        cameraAuthorized = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        microphoneAuthorized = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let photoStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        photosAuthorized = (photoStatus == .authorized || photoStatus == .limited)
    }

    public func requestCameraAndMic() async -> Bool {
        let cam = await AVCaptureDevice.requestAccess(for: .video)
        let mic = await AVCaptureDevice.requestAccess(for: .audio)
        cameraAuthorized = cam
        microphoneAuthorized = mic
        return cam
    }

    public func requestPhotosAddOnly() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        let ok = (status == .authorized || status == .limited)
        photosAuthorized = ok
        return ok
    }
}
