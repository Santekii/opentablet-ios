import Foundation

// MARK: - Декодер HID-репортов

/// Разбирает байты отчёта в TabletReport.
protocol TabletReportDecoding {
    var name: String { get }
    func decode(_ data: Data) -> TabletReport?
}

/// Эвристика для распространённых layouts Huion / XP-Pen / Gaomon / Parblo:
///   [reportID][flags][pressureHi pressureLo][xHi xLo][yHi yLo]…
/// Flags: бит 0 — tip, 1 — eraser, 2/3 — боковые кнопки.
final class HeuristicHIDDecoder: TabletReportDecoding {
    let name = "HID (эвристика)"

    func decode(_ data: Data) -> TabletReport? {
        guard data.count >= 8 else { return nil }
        let b = [UInt8](data)

        // Ищем начало репорта: первый байт — report ID, второй — флаги.
        // Некоторые планшеты шлют без ID — тогда начинаем с нуля.
        let offset = (b.count >= 9 && looksLikeReportID(b[0])) ? 1 : 0

        guard b.count >= offset + 8 else { return nil }

        let flags = b[offset]
        let pressure = UInt16(b[offset + 1]) << 8 | UInt16(b[offset + 2])
        let x = UInt16(b[offset + 3]) << 8 | UInt16(b[offset + 4])
        let y = UInt16(b[offset + 5]) << 8 | UInt16(b[offset + 6])

        // Проверка правдоподобия: координаты должны меняться в разумных пределах.
        guard x < 0xFF00, y < 0xFF00 else { return nil }

        var report = TabletReport(
            x: Double(x) / 32767.0,
            y: Double(y) / 32767.0,
            pressure: min(Double(pressure) / 2047.0, 1.0),
            tipSwitch: flags & 0x01 != 0,
            eraser: flags & 0x02 != 0,
            barrelButton1: flags & 0x04 != 0,
            barrelButton2: flags & 0x08 != 0,
            reportID: offset == 1 ? b[0] : 0,
            decoderName: name)

        // Тилт/rotation часто идут хвостом (байты 7..10).
        if b.count >= offset + 11 {
            let tiltX = Int16(bitPattern: UInt16(b[offset + 7]) << 8 | UInt16(b[offset + 8]))
            let tiltY = Int16(bitPattern: UInt16(b[offset + 9]) << 8 | UInt16(b[offset + 10]))
            if abs(Int(tiltX)) <= 63, abs(Int(tiltY)) <= 63 {
                report.tiltX = Double(tiltX) * 90.0 / 63.0
                report.tiltY = Double(tiltY) * 90.0 / 63.0
            }
        }

        // Нормализуем в 0...1 по типичному диапазону устройства (8 бит на ось
        // недостаточно — используем 15-битную шкалу, как у большинства HID).
        report.x = min(max(report.x, 0), 1)
        report.y = min(max(report.y, 0), 1)

        return report
    }

    private func looksLikeReportID(_ byte: UInt8) -> Bool {
        // Реалистичные report ID планшетов — чётные/малые значения;
        // грубая эвристика: не 0x00 и «флаги» ниже тоже не ID.
        return byte != 0 && byte < 0x40
    }
}

/// Декодер для моста (report id 0x80) — данные уже нормализованы мостом.
final class BridgeReportDecoder: TabletReportDecoding {
    let name = "UDP-мост"

    func decode(_ data: Data) -> TabletReport? {
        guard data.count >= 8 else { return nil }
        let b = [UInt8](data)
        guard b[0] == 0x80 || b[0] == 0x81 else { return nil }

        let flags = b[1]
        let pressure = UInt16(b[2]) << 8 | UInt16(b[3])
        let x = UInt16(b[4]) << 8 | UInt16(b[5])
        let y = UInt16(b[6]) << 8 | UInt16(b[7])

        return TabletReport(
            x: Double(x) / 32767.0,
            y: Double(y) / 32767.0,
            pressure: min(Double(pressure) / 2047.0, 1.0),
            tipSwitch: flags & 0x01 != 0,
            eraser: flags & 0x02 != 0,
            barrelButton1: flags & 0x04 != 0,
            barrelButton2: flags & 0x08 != 0,
            reportID: b[0],
            decoderName: name)
    }
}

/// Декодер Wacom (репорты 0x04/0x08/0x0C): координаты big-endian,
/// pressure 10 бит, tilt в байтах 7..8.
final class WacomHIDDecoder: TabletReportDecoding {
    let name = "Wacom HID"

    func decode(_ data: Data) -> TabletReport? {
        guard data.count >= 8 else { return nil }
        let b = [UInt8](data)
        guard b[0] == 0x04 || b[0] == 0x08 || b[0] == 0x0C || b[0] == 0x02 else { return nil }

        // Wacom: [id][flags/pressure-hi][pressure-lo x-hi][x-lo y-hi][y-lo …]
        let pressure = (UInt16(b[1] & 0x7F) << 8 | UInt16(b[2])) >> 2 // 10 бит → 0..1023
        let x = UInt16((b[2] & 0x03) << 8 | b[3])
        let y = UInt16((b[4] & 0x0F) << 8 | b[5])

        guard x < 0xFFFF, y < 0xFFFF else { return nil }

        var report = TabletReport(
            x: Double(x) / 32767.0,
            y: Double(y) / 32767.0,
            pressure: min(Double(pressure) / 1023.0, 1.0),
            tipSwitch: b[1] & 0x80 != 0 || x > 0 || y > 0,
            reportID: b[0],
            decoderName: name)

        if data.count >= 9 {
            let tilt = Int16(bitPattern: UInt16(b[7]) << 8 | UInt16(b[8]))
            report.tiltX = Double(tilt) * 60.0 / 60.0
        }
        return report
    }
}

// MARK: - Роутер декодеров

/// Подбирает декодер по VID/PID и report ID; фолбэк — эвристика.
final class TabletReportDecoderRouter {
    private let bridge = BridgeReportDecoder()
    private let wacom = WacomHIDDecoder()
    private let heuristic = HeuristicHIDDecoder()

    /// Известные VID/PID (для выбора декодера и отображения в DeviceView).
    struct Vendor: Equatable {
        let vid: UInt16
        let pid: UInt16
        let name: String
    }

    static let knownVendors: [Vendor] = [
        .init(vid: 0x256C, pid: 0x0041, name: "Huion"),
        .init(vid: 0x256C, pid: 0x0053, name: "XP-Pen"),
        .init(vid: 0x28BD, pid: 0x0091, name: "Gaomon"),
        .init(vid: 0x056A, pid: 0x0357, name: "Wacom Intuos"),
        .init(vid: 0x056A, pid: 0x0374, name: "Wacom One"),
        .init(vid: 0x5543, pid: 0x0092, name: "Parblo"),
    ]

    func decode(_ data: Data) -> TabletReport? {
        guard let first = data.first else { return nil }

        // Мост/симуляция — свои report id.
        if first == 0x80 || first == 0x81 {
            return bridge.decode(data)
        }
        // Wacom-подобные.
        if [0x02, 0x04, 0x08, 0x0C].contains(first), data.count >= 8 {
            let r = wacom.decode(data)
            if r != nil { return r }
        }
        return heuristic.decode(data)
    }

    func vendorName(vid: UInt16?, pid: UInt16?) -> String? {
        guard let vid, let pid else { return nil }
        return Self.knownVendors.first(where: { $0.vid == vid && $0.pid == pid })?.name
    }
}
