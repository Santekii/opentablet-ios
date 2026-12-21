import CoreGraphics
import Foundation
import UIKit

// MARK: - Ориентации

/// Менеджер ориентаций. Главная задача — согласовать «верх» планшета
/// с «верхом» экрана при повороте телефона (портрет ↔ ландшафт),
/// чтобы курсор/штрих не уезжали на 90°.
final class OrientationManager: ObservableObject {

    enum Mode: String, CaseIterable, Identifiable, Codable {
        /// Маппинг вращается вместе с телефоном.
        case followDevice
        /// Маппинг зафиксирован (всегда «портретный»), телефон можно крутить.
        case fixedPortrait

        var id: String { rawValue }

        var title: String {
            self == .followDevice ? "Следить за телефоном" : "Фикс (портрет)"
        }
    }

    @Published private(set) var deviceOrientation: UIDeviceOrientation = .portrait
    @Published private(set) var interfaceOrientation: UIInterfaceOrientation = .portrait

    /// Режим + ручной сдвиг на 90°-шаги, если у конкретного планшета
    /// «верх» определился наоборот (настраивается в Settings).
    @Published var mode: Mode = .followDevice
    @Published var offsetSteps: Int = 0

    // MARK: Activation

    private var observers: [NSObjectProtocol] = []

    func activate() {
        guard observers.isEmpty else { return } // onAppear может вызываться повторно

        // На iOS 16+ генерация уведомлений об ориентации включается
        // лениво — первый доступ к .orientation её запускает.
        _ = UIDevice.current.orientation

        let nc = NotificationCenter.default

        let devObs = nc.addObserver(
            forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                let o = UIDevice.current.orientation
                if o.isValidInterfaceOrientation {
                    self.deviceOrientation = o.interfaceOrientation
                }
        }

        let sceneObs = nc.addObserver(
            forName: UIScene.didActivateNotification, object: nil, queue: .main) { [weak self] _ in
                self?.refreshInterfaceOrientation()
        }

        observers = [devObs, sceneObs]
        refreshInterfaceOrientation()
    }

    func deactivate() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
    }

    private func refreshInterfaceOrientation() {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first else { return }
        interfaceOrientation = window.windowScene?.interfaceOrientation ?? .portrait
    }

    // MARK: Расчёт поворота маппинга

    /// Сколько шагов по 90° (по часовой) применить ко всему маппингу,
    /// чтобы «верх» планшета совпадал с «верхом» экрана.
    var mappingRotationSteps: Int {
        let base: Int
        switch mode {
        case .fixedPortrait:
            base = 0
        case .followDevice:
            // Экран в ландшафте → маппинг доворачиваем на 1 или 3 шага.
            switch interfaceOrientation {
            case .landscapeLeft: base = 1   // телефон повёрнут против часовой
            case .landscapeRight: base = 3  // по часовой
            default: base = 0               // портрет (и upside-down ≈ портрет)
            }
        }
        return ((base + offsetSteps) % 4 + 4) % 4
    }

    /// Углы в градусах для AreaTransform.rotationDegrees.
    var mappingRotationDegrees: Int { mappingRotationSteps * 90 }

    var isLandscape: Bool {
        interfaceOrientation == .landscapeLeft || interfaceOrientation == .landscapeRight
    }

    // MARK: Геометрия экрана (с учётом выреза и home indicator)

    /// Рабочая область экрана в пунктах с учётом safe area —
    /// важно для 13 mini: вырез сверху, индикатор снизу.
    func safeScreenBounds() -> CGRect {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first else {
            // Фолбэк под iPhone 13 mini: 360×780 pt.
            return CGRect(x: 0, y: 0, width: 360, height: 780)
        }
        let insets = window.safeAreaInsets
        return CGRect(x: insets.left,
                      y: insets.top,
                      width: window.bounds.width - insets.left - insets.right,
                      height: window.bounds.height - insets.top - insets.bottom)
    }

    /// Соотношение сторон рабочей области (ширина/высота в текущей ориентации).
    var screenAspect: CGFloat {
        let b = safeScreenBounds()
        return b.height > 0 ? b.width / b.height : 9.0 / 19.5
    }
}

extension UIDeviceOrientation {
    /// Валидна ли как ориентация интерфейса (не faceUp/faceDown/unknown).
    var isValidInterfaceOrientation: Bool {
        switch self {
        case .portrait, .landscapeLeft, .landscapeRight: return true
        default: return false
        }
    }

    var interfaceOrientation: UIInterfaceOrientation {
        switch self {
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        default: return .portrait
        }
    }
}
