import CoreGraphics
import Foundation

// MARK: - Зона

/// Режим вывода внутри зоны.
enum OutputMode: String, Codable, CaseIterable, Identifiable {
    /// Абсолютный: точка области → точка экрана 1:1.
    case absolute
    /// Относительный (artist mode): дельта пера × чувствительность.
    case relative

    var id: String { rawValue }

    var title: String {
        self == .absolute ? "Абсолютный" : "Относительный"
    }
}

/// Преобразование «участок планшета → участок экрана».
struct AreaTransform: Codable, Equatable {
    /// Участок активной области планшета (0...1), который маппится в эту зону.
    var sourceRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// Участок экрана (0...1), куда попадает результат.
    var targetRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)

    /// Поворот вокруг центра sourceRect: 0 / 90 / 180 / 270 (по часовой).
    var rotationDegrees: Int = 0
    var flipX: Bool = false
    var flipY: Bool = false

    /// Выход за sourceRect: обрезать или пропускать наружу.
    var clipSource: Bool = true

    var mode: OutputMode = .absolute
    var sensitivityX: Double = 1.0
    var sensitivityY: Double = 1.0

    /// Нормализовать точку внутри sourceRect в 0...1 (с учётом поворота/отражений).
    func mapNormalized(_ p: CGPoint) -> CGPoint? {
        let sr = sourceRect
        guard sr.width > 0, sr.height > 0 else { return nil }

        var u = (p.x - sr.minX) / sr.width
        var v = (p.y - sr.minY) / sr.height

        // Поворот на кратные 90° вокруг центра единичного квадрата.
        let steps = ((rotationDegrees % 360) + 360) % 360 / 90
        switch steps {
        case 1: (u, v) = (1 - v, u)      // 90° по часовой
        case 2: (u, v) = (1 - u, 1 - v)  // 180°
        case 3: (u, v) = (v, 1 - u)      // 270° по часовой
        default: break                   // 0°
        }

        if flipX { u = 1 - u }
        if flipY { v = 1 - v }

        let inside = u >= 0 && u <= 1 && v >= 0 && v <= 1
        if !inside {
            if clipSource { return nil }
            u = min(max(u, 0), 1)
            v = min(max(v, 0), 1)
        }

        let tr = targetRect
        return CGPoint(x: tr.minX + u * tr.width,
                       y: tr.minY + v * tr.height)
    }
}

/// Именованная зона маппинга (аналог display mapping в OpenTabletDriver).
struct MappingZone: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String = "Зона"
    var enabled: Bool = true
    var transform: AreaTransform = AreaTransform()

    static func == (lhs: MappingZone, rhs: MappingZone) -> Bool { lhs.id == rhs.id }
}

// MARK: - Профиль

/// Полный профиль маппинга.
struct MappingProfile: Codable, Equatable {
    var id: UUID = UUID()
    var name: String = "Профиль"
    /// Активная область планшета в нормализованных координатах дигитайзера
    /// (задаётся калибровкой по 4 углам или захватом границ).
    var tabletArea: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    var zones: [MappingZone] = [.fullScreen]

    static func == (lhs: MappingProfile, rhs: MappingProfile) -> Bool { lhs.id == rhs.id }
}

extension MappingZone {
    /// Один зона-на-весь экран.
    static var fullScreen: MappingZone {
        MappingZone(name: "Полный экран", transform: AreaTransform())
    }
}

// MARK: - Пресеты зон

enum ZonePreset: String, CaseIterable, Identifiable {
    case fullScreen = "Весь экран"
    case splitLR = "Сплит лево/право"
    case quadrants = "4 квадранта"
    case centerBox = "Центр → весь экран"

    var id: String { rawValue }

    func makeZones() -> [MappingZone] {
        switch self {
        case .fullScreen:
            return [.fullScreen]

        case .splitLR:
            let left = MappingZone(name: "Лево", transform: AreaTransform(
                sourceRect: CGRect(x: 0, y: 0, width: 0.5, height: 1),
                targetRect: CGRect(x: 0, y: 0, width: 0.5, height: 1)))
            let right = MappingZone(name: "Право", transform: AreaTransform(
                sourceRect: CGRect(x: 0.5, y: 0, width: 0.5, height: 1),
                targetRect: CGRect(x: 0.5, y: 0, width: 0.5, height: 1)))
            return [left, right]

        case .quadrants:
            func quad(_ name: String, _ sx: CGFloat, _ sy: CGFloat) -> MappingZone {
                MappingZone(name: name, transform: AreaTransform(
                    sourceRect: CGRect(x: sx, y: sy, width: 0.5, height: 0.5),
                    targetRect: CGRect(x: sx, y: sy, width: 0.5, height: 0.5)))
            }
            return [quad("ЛВ", 0, 0), quad("ПВ", 0.5, 0), quad("ЛН", 0, 0.5), quad("ПН", 0.5, 0.5)]

        case .centerBox:
            // Центральная часть планшета растягивается на весь экран —
            // как «уменьшенная область» в OTD.
            let z = MappingZone(name: "Центр", transform: AreaTransform(
                sourceRect: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
                targetRect: CGRect(x: 0, y: 0, width: 1, height: 1)))
            return [z]
        }
    }
}

// MARK: - Хранилище профилей

/// Профили в Documents/profiles.json.
final class ProfileStore: ObservableObject {
    @Published var profiles: [MappingProfile] = []
    @Published var currentID: UUID?

    private let fileURL: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("profiles.json")
    }()

    init() { load() }

    var current: MappingProfile {
        get { profiles.first(where: { $0.id == currentID }) ?? defaultProfile }
        set {
            if let idx = profiles.firstIndex(where: { $0.id == newValue.id }) {
                profiles[idx] = newValue
            } else {
                profiles.append(newValue)
            }
            currentID = newValue.id
            save()
        }
    }

    /// Профиль по умолчанию под iPhone 13 mini (360×780 pt, 19.5:9).
    var defaultProfile: MappingProfile {
        var p = MappingProfile(name: "iPhone 13 mini")
        p.zones = ZonePreset.fullScreen.makeZones()
        return p
    }

    func add(_ profile: MappingProfile) {
        profiles.append(profile)
        currentID = profile.id
        save()
    }

    func remove(id: UUID) {
        profiles.removeAll { $0.id == id }
        if currentID == id { currentID = profiles.first?.id }
        save()
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(Stored.self, from: data) else {
            let def = defaultProfile
            profiles = [def]
            currentID = def.id
            return
        }
        profiles = decoded.profiles.isEmpty ? [defaultProfile] : decoded.profiles
        currentID = decoded.currentID ?? profiles.first?.id
    }

    private func save() {
        let stored = Stored(profiles: profiles, currentID: currentID)
        if let data = try? JSONEncoder().encode(stored) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    private struct Stored: Codable {
        var profiles: [MappingProfile]
        var currentID: UUID?
    }
}
