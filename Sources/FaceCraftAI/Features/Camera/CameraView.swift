import PhotosUI
import SwiftUI
import UIKit

public struct CameraView: View {
    @ObservedObject var cameraManager: CameraManager
    @ObservedObject var permissionManager: PermissionManager
    @ObservedObject var presetStore: PresetStore

    @State private var selectedControl: BeautyControl = .skinSmooth
    @State private var showBeautyDrawer = false
    @State private var hideControls = false
    @State private var showingSavePreset = false
    @State private var newPresetName = ""
    @State private var selectedBGItem: PhotosPickerItem?
    @State private var baseZoom: CGFloat = 1.0

    public enum BeautyControl: String, CaseIterable, Identifiable {
        case skinSmooth = "Smooth"
        case skinGlow = "Glow"
        case faceSlim = "Slim"
        case jawline = "Jaw"
        case eyeSize = "Eyes"
        case eyeBrightness = "Bright"
        case teethWhitening = "Teeth"
        case dslrBokeh = "DSLR"
        case bgClean = "BG Clean"

        public var id: String { rawValue }
    }

    public init(
        cameraManager: CameraManager,
        permissionManager: PermissionManager,
        presetStore: PresetStore
    ) {
        self.cameraManager = cameraManager
        self.permissionManager = permissionManager
        self.presetStore = presetStore
    }

    public var body: some View {
        ZStack {
            Color(hex: 0x09090B).ignoresSafeArea()

            if permissionManager.cameraAuthorized {
                MetalPreviewView(cameraManager: cameraManager)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            hideControls.toggle()
                        }
                    }
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                cameraManager.setZoom(baseZoom * value)
                            }
                            .onEnded { _ in
                                baseZoom = cameraManager.zoomFactor
                            }
                    )
            } else {
                permissionPrompt
            }

            VStack(spacing: 0) {
                topBar
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                if let msg = cameraManager.statusMessage {
                    Text(msg)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color(hex: 0x18181B).opacity(0.9))
                        .clipShape(Capsule())
                        .padding(.top, 8)
                }

                Spacer()

                VStack(spacing: 12) {
                    if showBeautyDrawer && !hideControls {
                        beautyDrawer
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    bottomActionBar
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: showBeautyDrawer)
        .task {
            if !permissionManager.cameraAuthorized {
                let granted = await permissionManager.requestCameraAndMic()
                if granted {
                    await permissionManager.requestPhotosAddOnly()
                    cameraManager.start()
                }
            } else if !cameraManager.isRunning {
                cameraManager.start()
            }
        }
        .alert("Save Preset", isPresented: $showingSavePreset) {
            TextField("Preset name", text: $newPresetName)
            Button("Save") {
                presetStore.savePreset(name: newPresetName, settings: cameraManager.settings)
                newPresetName = ""
            }
            Button("Cancel", role: .cancel) { newPresetName = "" }
        }
    }

    private var permissionPrompt: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.fill")
                .font(.system(size: 44))
                .foregroundStyle(Color(hex: 0x8B5CF6))
            Text("Camera & Mic Access Required")
                .font(.headline)
                .foregroundStyle(.white)
            Text("FaceCraft AI processes all facial effects locally on your iPhone.")
                .font(.subheadline)
                .foregroundStyle(Color(hex: 0xA1A1AA))
                .multilineTextAlignment(.center)
            Button("Grant Access") {
                Task {
                    if await permissionManager.requestCameraAndMic() {
                        await permissionManager.requestPhotosAddOnly()
                        cameraManager.start()
                    }
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(hex: 0x8B5CF6))
        }
        .padding(24)
    }

    private var topBar: some View {
        HStack {
            if !hideControls {
                HStack(spacing: 6) {
                    Circle()
                        .fill(cameraManager.trackingConfidence > 0.3 ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(cameraManager.trackingConfidence > 0.3 ? "Face Tracked" : "No Face")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial)
                .clipShape(Capsule())
            }

            Spacer()

            HStack(spacing: 10) {
                if !hideControls {
                    Button {
                        let nextZoom: CGFloat = cameraManager.zoomFactor < 1.5 ? 2.0 : (cameraManager.zoomFactor < 2.5 ? 3.0 : 1.0)
                        baseZoom = nextZoom
                        cameraManager.setZoom(nextZoom)
                    } label: {
                        Text(String(format: "%.1fx", cameraManager.zoomFactor))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .frame(width: 42, height: 38)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                    }

                    Button {
                        showingSavePreset = true
                    } label: {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                    }
                }

                Button {
                    cameraManager.switchCamera()
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(.ultraThinMaterial)
                        .clipShape(Circle())
                }
            }
        }
    }

    private var beautyDrawer: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button("Reset") {
                        cameraManager.settings = .neutral
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color(hex: 0x09090B).opacity(0.85))
                    .foregroundStyle(.white)
                    .clipShape(Capsule())

                    ForEach(presetStore.allPresets) { preset in
                        Button(preset.name) {
                            cameraManager.settings = preset.settings
                        }
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            cameraManager.settings == preset.settings
                                ? Color(hex: 0x8B5CF6)
                                : Color(hex: 0x09090B).opacity(0.85)
                        )
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                    }
                }
            }

            HStack(spacing: 10) {
                Text(selectedControl.rawValue)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 52, alignment: .leading)

                Slider(value: activeBinding, in: 0...100, step: 1)
                    .tint(Color(hex: 0x8B5CF6))

                Text("\(Int(activeBinding.wrappedValue))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color(hex: 0xA1A1AA))
                    .frame(width: 28, alignment: .trailing)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(BeautyControl.allCases) { control in
                        Button(control.rawValue) {
                            selectedControl = control
                        }
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(selectedControl == control ? Color(hex: 0x8B5CF6) : Color(hex: 0x09090B).opacity(0.85))
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                    }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button {
                        cameraManager.settings.watermarkEnabled.toggle()
                    } label: {
                        Label("Watermark", systemImage: "signature")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(cameraManager.settings.watermarkEnabled ? Color(hex: 0x8B5CF6) : Color(hex: 0x09090B).opacity(0.85))
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                    }

                    Button {
                        cameraManager.settings.eyeContact.toggle()
                    } label: {
                        Label("Eye Contact", systemImage: "eye.circle.fill")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(cameraManager.settings.eyeContact ? Color(hex: 0x8B5CF6) : Color(hex: 0x09090B).opacity(0.85))
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                    }

                    PhotosPicker(selection: $selectedBGItem, matching: .images) {
                        Label("BG Photo", systemImage: "photo.fill")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(cameraManager.hasCustomBackground ? Color(hex: 0x8B5CF6) : Color(hex: 0x09090B).opacity(0.85))
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                    }
                    .onChange(of: selectedBGItem) { _, newItem in
                        Task {
                            if let newItem,
                               let data = try? await newItem.loadTransferable(type: Data.self),
                               let uiImage = UIImage(data: data) {
                                cameraManager.setCustomBackground(uiImage)
                            }
                        }
                    }

                    if cameraManager.hasCustomBackground {
                        Button("Clear BG") {
                            selectedBGItem = nil
                            cameraManager.setCustomBackground(nil)
                        }
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.red.opacity(0.75))
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                    }

                    Text("Filter")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color(hex: 0xA1A1AA))
                    ForEach(BeautySettings.availableFilters, id: \.self) { filter in
                        Button(filter) {
                            cameraManager.settings.colorFilter = filter
                        }
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(cameraManager.settings.colorFilter == filter ? Color(hex: 0x8B5CF6) : Color(hex: 0x09090B).opacity(0.85))
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                    }
                }
            }
        }
        .padding(8)
        .background(Color(hex: 0x18181B).opacity(0.84))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var bottomActionBar: some View {
        HStack {
            if !hideControls {
                Button {
                    cameraManager.showOriginal.toggle()
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: cameraManager.showOriginal ? "eye.slash.fill" : "eye.fill")
                            .font(.system(size: 18))
                        Text(cameraManager.showOriginal ? "Original" : "Compare")
                            .font(.caption2)
                    }
                    .foregroundStyle(.white)
                    .frame(width: 64, height: 48)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
            } else {
                Spacer().frame(width: 64)
            }

            Spacer()

            HStack(spacing: 18) {
                Button {
                    cameraManager.toggleRecording()
                } label: {
                    ZStack {
                        Circle()
                            .stroke(.white, lineWidth: 3.5)
                            .frame(width: 62, height: 62)
                        RoundedRectangle(cornerRadius: cameraManager.isRecording ? 7 : 25)
                            .fill(Color(hex: 0xFF3B30))
                            .frame(
                                width: cameraManager.isRecording ? 24 : 50,
                                height: cameraManager.isRecording ? 24 : 50
                            )
                            .animation(.easeInOut(duration: 0.2), value: cameraManager.isRecording)
                    }
                }

                if cameraManager.isRecording {
                    Button {
                        cameraManager.togglePauseRecording()
                    } label: {
                        Image(systemName: cameraManager.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                    }
                    .transition(.scale.combined(with: .opacity))
                } else if !hideControls {
                    Button {
                        cameraManager.capturePhoto()
                    } label: {
                        Image(systemName: "camera.aperture")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                    }
                }
            }

            Spacer()

            if !hideControls {
                Button {
                    showBeautyDrawer.toggle()
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 18))
                        Text("Beauty")
                            .font(.caption2)
                    }
                    .foregroundStyle(showBeautyDrawer ? Color(hex: 0x8B5CF6) : .white)
                    .frame(width: 64, height: 48)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
            } else {
                Spacer().frame(width: 64)
            }
        }
    }

    private var activeBinding: Binding<Float> {
        switch selectedControl {
        case .skinSmooth: return $cameraManager.settings.skinSmooth
        case .skinGlow: return $cameraManager.settings.skinGlow
        case .faceSlim: return $cameraManager.settings.faceSlim
        case .jawline: return $cameraManager.settings.jawline
        case .eyeSize: return $cameraManager.settings.eyeSize
        case .eyeBrightness: return $cameraManager.settings.eyeBrightness
        case .teethWhitening: return $cameraManager.settings.teethWhitening
        case .dslrBokeh: return $cameraManager.settings.dslrBokeh
        case .bgClean: return $cameraManager.settings.bgClean
        }
    }
}

extension Color {
    init(hex: UInt32) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
