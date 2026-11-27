import Foundation

public struct BeautySettings: Codable, Equatable, Sendable {
    public var skinSmooth: Float
    public var skinGlow: Float
    public var skinTone: Float
    public var faceSlim: Float
    public var jawline: Float
    public var eyeSize: Float
    public var eyeBrightness: Float
    public var eyeColor: String
    public var teethWhitening: Float
    public var noseWidth: Float
    public var lipSize: Float
    public var lipColor: String
    public var hairColor: String
    public var hairShine: Float
    public var hairVolume: Float
    public var beardColor: String
    public var beardDensity: Float
    public var darkCircleRemoval: Float
    public var dslrBokeh: Float
    public var bgClean: Float
    public var eyeContact: Bool
    public var watermarkEnabled: Bool
    public var colorFilter: String

    public init(
        skinSmooth: Float = 0,
        skinGlow: Float = 0,
        skinTone: Float = 0,
        faceSlim: Float = 0,
        jawline: Float = 0,
        eyeSize: Float = 0,
        eyeBrightness: Float = 0,
        eyeColor: String = "original",
        teethWhitening: Float = 0,
        noseWidth: Float = 0,
        lipSize: Float = 0,
        lipColor: String = "original",
        hairColor: String = "original",
        hairShine: Float = 0,
        hairVolume: Float = 0,
        beardColor: String = "original",
        beardDensity: Float = 0,
        darkCircleRemoval: Float = 0,
        dslrBokeh: Float = 0,
        bgClean: Float = 0,
        eyeContact: Bool = false,
        watermarkEnabled: Bool = true,
        colorFilter: String = "None"
    ) {
        self.skinSmooth = skinSmooth
        self.skinGlow = skinGlow
        self.skinTone = skinTone
        self.faceSlim = faceSlim
        self.jawline = jawline
        self.eyeSize = eyeSize
        self.eyeBrightness = eyeBrightness
        self.eyeColor = eyeColor
        self.teethWhitening = teethWhitening
        self.noseWidth = noseWidth
        self.lipSize = lipSize
        self.lipColor = lipColor
        self.hairColor = hairColor
        self.hairShine = hairShine
        self.hairVolume = hairVolume
        self.beardColor = beardColor
        self.beardDensity = beardDensity
        self.darkCircleRemoval = darkCircleRemoval
        self.dslrBokeh = dslrBokeh
        self.bgClean = bgClean
        self.eyeContact = eyeContact
        self.watermarkEnabled = watermarkEnabled
        self.colorFilter = colorFilter
    }

    public static let availableFilters = ["None", "Studio Matte", "Candlelight", "Neon Studio", "Filmy", "Studio Pro", "Soft Warm", "Cinematic", "Golden", "Rosy", "Crisp", "B&W"]

    public static let neutral = BeautySettings()
}

public struct BeautyPreset: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var settings: BeautySettings
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, settings: BeautySettings, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.settings = settings
        self.createdAt = createdAt
    }

    public static let builtIn: [BeautyPreset] = [
        BeautyPreset(
            name: "Natural",
            settings: BeautySettings(skinSmooth: 35, skinGlow: 25, faceSlim: 12, eyeSize: 12, eyeBrightness: 20, teethWhitening: 40, colorFilter: "Soft Warm")
        ),
        BeautyPreset(
            name: "Studio",
            settings: BeautySettings(skinSmooth: 55, skinGlow: 45, faceSlim: 22, jawline: 18, eyeSize: 18, eyeBrightness: 45, teethWhitening: 60, dslrBokeh: 45, colorFilter: "Crisp")
        ),
        BeautyPreset(
            name: "DSLR Pro",
            settings: BeautySettings(skinSmooth: 45, skinGlow: 40, faceSlim: 15, jawline: 15, eyeSize: 12, eyeBrightness: 35, teethWhitening: 50, dslrBokeh: 80, colorFilter: "Cinematic")
        ),
        BeautyPreset(
            name: "Glamour",
            settings: BeautySettings(skinSmooth: 75, skinGlow: 80, faceSlim: 38, jawline: 30, eyeSize: 32, eyeBrightness: 65, teethWhitening: 85, colorFilter: "Rosy")
        ),
        BeautyPreset(
            name: "Cinematic",
            settings: BeautySettings(skinSmooth: 30, skinGlow: 30, faceSlim: 10, eyeSize: 8, eyeBrightness: 40, teethWhitening: 35, colorFilter: "Cinematic")
        ),
        BeautyPreset(
            name: "Professional",
            settings: BeautySettings(skinSmooth: 40, skinGlow: 30, faceSlim: 8, eyeSize: 8, eyeBrightness: 30, teethWhitening: 50, colorFilter: "Golden")
        ),
    ]
}

@MainActor
public final class PresetStore: ObservableObject {
    @Published public private(set) var customPresets: [BeautyPreset] = []
    private let storageKey = "facecraft_custom_presets_v1"

    public init() {
        load()
    }

    public var allPresets: [BeautyPreset] {
        BeautyPreset.builtIn + customPresets
    }

    public func savePreset(name: String, settings: BeautySettings) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        customPresets.append(BeautyPreset(name: trimmed, settings: settings))
        persist()
    }

    public func deleteCustomPreset(id: UUID) {
        customPresets.removeAll { $0.id == id }
        persist()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([BeautyPreset].self, from: data) else {
            return
        }
        customPresets = decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(customPresets) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}
