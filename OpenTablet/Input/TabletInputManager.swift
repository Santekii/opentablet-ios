import Combine
import Foundation
import QuartzCore

/// Оркеструет транспорты → декодер → сглаживание → публикацию отчётов.
final class TabletInputManager: ObservableObject {

    // MARK: Published

    /// Последний отчёт (для UI: DeviceView, CanvasView).
    @Published private(set) var latest: TabletReport?
    /// Последняя сырая точка ДО калибровки (для захвата активной области).
    @Published private(set) var rawPoint: CGPoint?
    @Published private(set) var state: InputConnectionState = .idle
    /// Отчётов в секунду.
    @Published private(set) var reportRate: Double = 0

    // MARK: Настройка пайплайна (выставляется из UI/settings)

    var source: InputSource = .auto { didSet { applySource() } }
    var udpPort: Int = 6720
    var simulatedSpeed: Double = 1.0

    /// Калибровка активной области: сырые координаты дигитайзера мапятся
    /// в tabletArea профиля. corners — 4 угла (TL, TR, BR, BL) в нормализованных
    /// координатах дигитайзера; если nil — область = весь дигитайзер.
    var calibration: CalibrationData?

    // MARK: Приватное

    private let router = TabletReportDecoderRouter()
    private var accessory: AccessoryTransport?
    private var bridge: NetworkBridgeTransport?
    private var simulated: SimulatedTransport?

    private var smoothedX: Double?
    private var smoothedY: Double?
    private var smoothingAlpha: Double = 0.35

    private var rateWindow: [TimeInterval] = []
    private var rateTimer: Timer?
    private var wasDown = false

    /// Вызывается при опускании пера (для haptics).
    var onPenDown: (() -> Void)?

    // MARK: Lifecycle

    func start() {
        applySource()
        rateTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = CACurrentMediaTime()
            self.rateWindow.removeAll { now - $0 > 1.0 }
            self.reportRate = Double(self.rateWindow.count)
        }
    }

    func stop() {
        accessory?.stop(); accessory = nil
        bridge?.stop(); bridge = nil
        simulated?.stop(); simulated = nil
        state = .idle
    }

    private func applySource() {
        // Гасим всё, потом поднимаем нужное.
        accessory?.stop(); accessory = nil
        bridge?.stop(); bridge = nil
        simulated?.stop(); simulated = nil
        state = .idle

        switch source {
        case .auto:
            let acc = AccessoryTransport()
            acc.onData = { [weak self] in self?.accept($0) }
            acc.onStateChange = { [weak self] s in
                guard let self else { return }
                // USB приоритетнее; если не подключился — фолбэк на мост.
                if s.isConnected {
                    self.state = s
                    self.bridge?.stop(); self.bridge = nil
                    self.simulated?.stop(); self.simulated = nil
                } else {
                    self.startBridgeFallback()
                }
            }
            acc.start()
            accessory = acc

        case .usb:
            let acc = AccessoryTransport()
            acc.onData = { [weak self] in self?.accept($0) }
            acc.onStateChange = { [weak self] s in self?.state = s }
            acc.start()
            accessory = acc

        case .bridge:
            startBridgeFallback()

        case .simulated:
            let sim = SimulatedTransport()
            sim.speed = simulatedSpeed
            sim.onData = { [weak self] in self?.accept($0) }
            sim.onStateChange = { [weak self] s in self?.state = s }
            sim.start()
            simulated = sim
        }
    }

    private func startBridgeFallback() {
        let br = NetworkBridgeTransport(port: udpPort)
        br.onData = { [weak self] in self?.accept($0) }
        br.onStateChange = { [weak self] s in self?.state = s }
        br.start()
        bridge = br
    }

    // MARK: Приём отчёта

    private func accept(_ data: Data) {
        guard var report = router.decode(data) else { return }

        rawPoint = CGPoint(x: report.x, y: report.y)

        // Калибровка: дигитайзер → активная область.
        if let cal = calibration, let p = cal.apply(to: CGPoint(x: report.x, y: report.y)) {
            report.x = Double(p.x)
            report.y = Double(p.y)
        }

        // Сглаживание (EMA).
        let alpha = smoothingAlpha
        if alpha > 0 {
            if let sx = smoothedX, let sy = smoothedY {
                report.x = alpha * report.x + (1 - alpha) * sx
                report.y = alpha * report.y + (1 - alpha) * sy
            }
            smoothedX = report.x
            smoothedY = report.y
        }

        // Haptics при опускании пера.
        if report.isDown, !wasDown { onPenDown?() }
        wasDown = report.isDown

        rateWindow.append(report.timestamp)
        latest = report
    }

    func setSmoothing(_ alpha: Double) {
        smoothingAlpha = min(max(alpha, 0), 0.95)
    }
}

// MARK: - Калибровка по 4 углам

/// Прямая преобразование из координат дигитайзера в активную область
/// через билинейную интерполяцию по 4 углам (как «область» в OTD).
struct CalibrationData: Codable, Equatable {
    /// TL, TR, BR, BL — нормализованные координаты дигитайзера.
    var corners: [CGPoint]

    static var identity: CalibrationData {
        CalibrationData(corners: [
            CGPoint(x: 0, y: 0),
            CGPoint(x: 1, y: 0),
            CGPoint(x: 1, y: 1),
            CGPoint(x: 0, y: 1),
        ])
    }

    /// Точка в координатах активной области (0...1) или nil вне области.
    func apply(to p: CGPoint) -> CGPoint? {
        // Обратная билинейная интерполяция: ищем (u,v) такие, что
        // bilinear(u,v) == p. Решаем итеративно (Ньютон, 8 шагов — хватает).
        var u = min(max(p.x, 0), 1)
        var v = min(max(p.y, 0), 1)

        for _ in 0..<8 {
            let q = bilinear(u: u, v: v)
            let ex = p.x - q.x
            let ey = p.y - q.y
            if abs(ex) < 1e-6 && abs(ey) < 1e-6 { break }

            // Частные производные.
            let (tl, tr, br, bl) = (corners[0], corners[1], corners[2], corners[3])
            let dxdu = (tr.x - tl.x) * (1 - v) + (br.x - tr.x) * v
            let dvdu = (bl.x - tl.x) * (1 - u) + (br.x - bl.x) * u
            let dxdv = (tr.x - tl.x) * u + (br.x - tr.x) * (1 - u)
            let dydu = (tr.y - tl.y) * (1 - v) + (br.y - tr.y) * v
            let dvdy = (bl.y - tl.y) * (1 - u) + (br.y - bl.y) * u
            let dydv = (tr.y - tl.y) * u + (br.y - tr.y) * (1 - u)

            let det = dxdu * dydv - dxdv * dydu
            guard abs(det) > 1e-9 else { break }

            u += (ex * dydv - ey * dxdv) / det
            v += (dydu * ex - dvdu * ey) / det
        }

        guard u >= -0.02, u <= 1.02, v >= -0.02, v <= 1.02 else { return nil }
        return CGPoint(x: min(max(u, 0), 1), y: min(max(v, 0), 1))
    }

    private func bilinear(u: Double, v: Double) -> CGPoint {
        let (tl, tr, br, bl) = (corners[0], corners[1], corners[2], corners[3])
        let x = tl.x * (1 - u) * (1 - v) + tr.x * u * (1 - v)
              + br.x * u * v + bl.x * (1 - u) * v
        let y = tl.y * (1 - u) * (1 - v) + tr.y * u * (1 - v)
              + br.y * u * v + bl.y * (1 - u) * v
        return CGPoint(x: x, y: y)
    }
}
