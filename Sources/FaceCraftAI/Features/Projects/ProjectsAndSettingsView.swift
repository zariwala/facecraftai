import SwiftUI

public struct PresetsView: View {
    @ObservedObject var presetStore: PresetStore
    @ObservedObject var cameraManager: CameraManager
    var onApply: (() -> Void)?

    public init(
        presetStore: PresetStore,
        cameraManager: CameraManager,
        onApply: (() -> Void)? = nil
    ) {
        self.presetStore = presetStore
        self.cameraManager = cameraManager
        self.onApply = onApply
    }

    public var body: some View {
        NavigationStack {
            List {
                Section("Built-in Presets") {
                    ForEach(BeautyPreset.builtIn) { preset in
                        presetRow(preset, canDelete: false)
                    }
                }

                Section("My Presets") {
                    if presetStore.customPresets.isEmpty {
                        Text("Save a look from the Camera screen to see it here.")
                            .foregroundStyle(Color(hex: 0xA1A1AA))
                    } else {
                        ForEach(presetStore.customPresets) { preset in
                            presetRow(preset, canDelete: true)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(hex: 0x09090B))
            .navigationTitle("Presets")
        }
    }

    private func presetRow(_ preset: BeautyPreset, canDelete: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(preset.name)
                    .font(.headline)
                    .foregroundStyle(.white)
                Text("Smooth \(Int(preset.settings.skinSmooth)) • Glow \(Int(preset.settings.skinGlow)) • Slim \(Int(preset.settings.faceSlim)) • Teeth \(Int(preset.settings.teethWhitening))")
                    .font(.caption)
                    .foregroundStyle(Color(hex: 0xA1A1AA))
            }
            Spacer()
            Button(cameraManager.settings == preset.settings ? "Active" : "Apply") {
                cameraManager.settings = preset.settings
                cameraManager.statusMessage = "\(preset.name) applied"
                onApply?()
            }
            .buttonStyle(.borderedProminent)
            .tint(cameraManager.settings == preset.settings ? Color.green : Color(hex: 0x8B5CF6))
        }
        .listRowBackground(Color(hex: 0x18181B))
        .swipeActions(edge: .trailing) {
            if canDelete {
                Button("Delete", role: .destructive) {
                    presetStore.deleteCustomPreset(id: preset.id)
                }
            }
        }
    }
}

public struct SettingsView: View {
    public init() {}

    public var body: some View {
        NavigationStack {
            List {
                Section("Processing & Privacy") {
                    LabeledContent("Processing", value: "On-device Metal GPU")
                    LabeledContent("Tracking", value: "Apple Vision")
                    LabeledContent("Watermark", value: "None")
                    LabeledContent("Cloud Upload", value: "Disabled (Offline)")
                }
                .listRowBackground(Color(hex: 0x18181B))

                Section("Export Defaults") {
                    LabeledContent("Resolution", value: "1080p")
                    LabeledContent("Frame Rate", value: "30 FPS")
                    LabeledContent("Format", value: "MP4 (H.264 + AAC)")
                }
                .listRowBackground(Color(hex: 0x18181B))
            }
            .scrollContentBackground(.hidden)
            .background(Color(hex: 0x09090B))
            .navigationTitle("Settings")
        }
    }
}
