import SwiftUI

@main
public struct FaceCraftAIApp: App {
    @StateObject private var cameraManager = CameraManager()
    @StateObject private var permissionManager = PermissionManager()
    @StateObject private var presetStore = PresetStore()
    @State private var selectedTab = 0

    public init() {}

    public var body: some Scene {
        WindowGroup {
            TabView(selection: $selectedTab) {
                CameraView(
                    cameraManager: cameraManager,
                    permissionManager: permissionManager,
                    presetStore: presetStore
                )
                .tag(0)
                .tabItem {
                    Label("Camera", systemImage: "camera.fill")
                }

                PresetsView(
                    presetStore: presetStore,
                    cameraManager: cameraManager,
                    onApply: { selectedTab = 0 }
                )
                .tag(1)
                .tabItem {
                    Label("Presets", systemImage: "slider.horizontal.3")
                }

                SettingsView()
                    .tag(2)
                    .tabItem {
                        Label("Settings", systemImage: "gearshape.fill")
                    }
            }
            .tint(Color(hex: 0x8B5CF6))
            .preferredColorScheme(.dark)
        }
    }
}
