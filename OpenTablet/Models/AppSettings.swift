import Combine
import Foundation

/// Настройки приложения в UserDefaults.
final class AppSettings: ObservableObject {
    private var cancellables = Set<AnyCancellable>()

    // MARK: Ключи

    private enum Key: String {
        case inputSource
        case udpPort
        case orientationMode
        case orientationOffsetSteps
        case pressureGamma
        case smoothing
        case hapticsOnPenDown
        case aspectCorrection
        case showZonesOverlay
        case simulatedSpeed
        case bridgeHost
    }

    private let defaults = UserDefaults.standard

    private func object<T>(for key: Key, default def: T) -> T {
        if let v = defaults.object(forKey: key.rawValue) as? T { return v }
        return def
    }

    // MARK: published-обёртки

    @Published var inputSourceRaw: String
    @Published var udpPortRaw: Int
    @Published var orientationModeRaw: String
    @Published var orientationOffsetStepsRaw: Int
    @Published var pressureGammaRaw: Double
    @Published var smoothingRaw: Double
    @Published var hapticsOnPenDownRaw: Bool
    @Published var aspectCorrectionRaw: Bool
    @Published var showZonesOverlayRaw: Bool
    @Published var simulatedSpeedRaw: Double
    @Published var bridgeHostRaw: String

    init() {
        inputSourceRaw = defaults.string(forKey: Key.inputSource.rawValue) ?? InputSource.auto.rawValue
        udpPortRaw = defaults.integer(forKey: Key.udpPort.rawValue) == 0 ? 6720 : defaults.integer(forKey: Key.udpPort.rawValue)
        orientationModeRaw = defaults.string(forKey: Key.orientationMode.rawValue) ?? OrientationManager.Mode.followDevice.rawValue
        orientationOffsetStepsRaw = defaults.object(forKey: Key.orientationOffsetSteps.rawValue) as? Int ?? 0
        pressureGammaRaw = defaults.object(forKey: Key.pressureGamma.rawValue) as? Double ?? 1.0
        smoothingRaw = defaults.object(forKey: Key.smoothing.rawValue) as? Double ?? 0.35
        hapticsOnPenDownRaw = defaults.object(forKey: Key.hapticsOnPenDown.rawValue) as? Bool ?? true
        aspectCorrectionRaw = defaults.object(forKey: Key.aspectCorrection.rawValue) as? Bool ?? false
        showZonesOverlayRaw = defaults.object(forKey: Key.showZonesOverlay.rawValue) as? Bool ?? true
        simulatedSpeedRaw = defaults.object(forKey: Key.simulatedSpeed.rawValue) as? Double ?? 1.0
        bridgeHostRaw = defaults.string(forKey: Key.bridgeHost.rawValue) ?? ""

        // Автосохранение при изменении.
        Publishers.CombineLatest4(
            $inputSourceRaw, $udpPortRaw, $orientationModeRaw, $orientationOffsetStepsRaw)
            .sink { [weak self] a, b, c, d in
                guard let self else { return }
                self.defaults.set(a, forKey: Key.inputSource.rawValue)
                self.defaults.set(b, forKey: Key.udpPort.rawValue)
                self.defaults.set(c, forKey: Key.orientationMode.rawValue)
                self.defaults.set(d, forKey: Key.orientationOffsetSteps.rawValue)
            }.store(in: &cancellables)

        Publishers.CombineLatest4(
            $pressureGammaRaw, $smoothingRaw, $hapticsOnPenDownRaw, $aspectCorrectionRaw)
            .sink { [weak self] a, b, c, d in
                guard let self else { return }
                self.defaults.set(a, forKey: Key.pressureGamma.rawValue)
                self.defaults.set(b, forKey: Key.smoothing.rawValue)
                self.defaults.set(c, forKey: Key.hapticsOnPenDown.rawValue)
                self.defaults.set(d, forKey: Key.aspectCorrection.rawValue)
            }.store(in: &cancellables)

        Publishers.CombineLatest3($showZonesOverlayRaw, $simulatedSpeedRaw, $bridgeHostRaw)
            .sink { [weak self] a, b, c in
                guard let self else { return }
                self.defaults.set(a, forKey: Key.showZonesOverlay.rawValue)
                self.defaults.set(b, forKey: Key.simulatedSpeed.rawValue)
                self.defaults.set(c, forKey: Key.bridgeHost.rawValue)
            }.store(in: &cancellables)
    }

    // MARK: typed accessors

    var inputSource: InputSource {
        get { InputSource(rawValue: inputSourceRaw) ?? .auto }
        set { inputSourceRaw = newValue.rawValue }
    }

    var udpPort: Int {
        get { udpPortRaw }
        set { udpPortRaw = newValue }
    }

    var orientationMode: OrientationManager.Mode {
        get { OrientationManager.Mode(rawValue: orientationModeRaw) ?? .followDevice }
        set { orientationModeRaw = newValue.rawValue }
    }

    var orientationOffsetSteps: Int {
        get { ((orientationOffsetStepsRaw % 4) + 4) % 4 }
        set { orientationOffsetStepsRaw = ((newValue % 4) + 4) % 4 }
    }

    ///Gamma-кривая давления: width ∝ pressure^gamma.
    var pressureGamma: Double {
        get { pressureGammaRaw }
        set { pressureGammaRaw = newValue }
    }

    /// Сглаживание координат (0 — выкл, 0.95 — сильное). EMA-коэффициент.
    var smoothing: Double {
        get { min(max(smoothingRaw, 0), 0.95) }
        set { smoothingRaw = newValue }
    }

    var hapticsOnPenDown: Bool {
        get { hapticsOnPenDownRaw }
        set { hapticsOnPenDownRaw = newValue }
    }

    /// Коррекция пропорций: если включена, маппинг учитывает соотношение
    /// сторон планшета и экрана (иначе — простое растяжение).
    var aspectCorrection: Bool {
        get { aspectCorrectionRaw }
        set { aspectCorrectionRaw = newValue }
    }

    var showZonesOverlay: Bool {
        get { showZonesOverlayRaw }
        set { showZonesOverlayRaw = newValue }
    }

    var simulatedSpeed: Double {
        get { simulatedSpeedRaw }
        set { simulatedSpeedRaw = newValue }
    }

    var bridgeHost: String {
        get { bridgeHostRaw }
        set { bridgeHostRaw = newValue }
    }
}
