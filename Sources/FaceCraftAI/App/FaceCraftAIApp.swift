import SwiftUI

@main
public struct FaceCraftAIApp: App {
    @StateObject private var cameraManager = CameraManager()
    @StateObject private var permissionManager = PermissionManager()
    @StateObject private var presetStore = PresetStore()

    public init() {}

    public var body: some Scene {
        WindowGroup {
            TabView {
                CameraView(
                    cameraManager: cameraManager,
                    permissionManager: permissionManager,
                    presetStore: presetStore
                )
                .tabItem {
                    Label("Camera", systemImage: "camera.fill")
                }

                PresetsView(
                    presetStore: presetStore,
                    cameraManager: cameraManager
                )
                .tabItem {
                    Label("Presets", systemImage: "slider.horizontal.3")
                }

                SettingsView()
                    .tabItem {
                        Label("Settings", systemImage: "gearshape.fill")
                    }
            }
            .tint(Color(hex: 0x8B5CF6))
            .preferredColorScheme(.dark)
        }
    }
}
