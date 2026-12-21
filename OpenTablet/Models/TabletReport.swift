import CoreGraphics
import Foundation
import QuartzCore

/// Один сырой/раскодированный отчёт от планшета (перо или палец).
struct TabletReport {
    /// Нормализованные координаты внутри активной области планшета. 0...1, y вниз.
    var x: Double
    var y: Double
    /// Давление 0...1 (перо) либо 1 для касания пальцем.
    var pressure: Double
    /// Угол поворота пера (градусы), если планшет его отдаёт.
    var rotation: Double?
    /// Наклон по X/Y в градусах, если доступен.
    var tiltX: Double?
    var tiltY: Double?

    var tipSwitch: Bool = false
    var eraser: Bool = false
    var barrelButton1: Bool = false
    var barrelButton2: Bool = false
    /// Кольцевой сенсор (когда палец касается пера).
    var touchRing: Bool = false

    var reportID: UInt8 = 0
    /// Имя декодера, который разобрал отчёт (для отладки в DeviceView).
    var decoderName: String = "—"
    /// Время приёма (mach-абсолютное), для расчёта частоты кадров.
    var timestamp: TimeInterval = CACurrentMediaTime()

    var isDown: Bool { tipSwitch || eraser }

    /// Точка в координатах активной области (0...1, y вниз).
    var point: CGPoint { CGPoint(x: x, y: y) }
}

/// Состояние подключения источника ввода.
enum InputConnectionState: Equatable {
    case idle
    case searching
    case connected(String)   // имя устройства/источника
    case failed(String)      // ошибка

    var label: String {
        switch self {
        case .idle: return "Ожидание"
        case .searching: return "Поиск…"
        case .connected(let name): return name
        case .failed(let reason): return "Ошибка: \(reason)"
        }
    }

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

/// Источник ввода.
enum InputSource: String, CaseIterable, Codable, Identifiable {
    case auto       // USB-аксессуар → мост → симуляция (по доступности)
    case usb        // только External Accessory (USB HID через адаптер)
    case bridge     // только UDP-мост (ESP32 / ПК с OTD)
    case simulated  // встроенный генератор для проверки зон

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Авто"
        case .usb: return "USB (аксессуар)"
        case .bridge: return "UDP-мост"
        case .simulated: return "Симуляция"
        }
    }
}
