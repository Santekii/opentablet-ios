import ExternalAccessory
import Foundation

/// Общий контракт источника данных с планшета.
protocol TabletTransport: AnyObject {
    /// Вызывается на каждый успешный приём байтов от устройства.
    var onData: ((Data) -> Void)? { get set }
    /// Смена состояния подключения.
    var onStateChange: ((InputConnectionState) -> Void)? { get set }

    func start()
    func stop()
}

// MARK: - USB HID через External Accessory

/// Читает сырые HID-репорты с USB-планшета, подключённого через
/// Lightning/USB-C адаптер. EASession открывается по любому протоколу,
/// который заявляет аксессуар (список из Info.plist — приоритетный).
final class AccessoryTransport: TabletTransport {
    var onData: ((Data) -> Void)?
    var onStateChange: ((InputConnectionState) -> Void)?

    private let manager = EAAccessoryManager.shared
    private var session: EASession?
    private var accessory: EAAccessory?
    private var buffer = Data()

    private static let preferredProtocols = [
        "com.apple.external-accessory.wireless-adapter",
        "com.apple.external-accessory.wireless-adapter.dongle",
        "net.opentabletdriver.hid",
        "com.huion.ea.protocol",
        "com.xppen.ea.protocol",
        "com.wacom.ea.protocol",
    ]

    func start() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(didConnect),
            name: EAAccessoryDidConnectNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(didDisconnect),
            name: EAAccessoryDidDisconnectNotification, object: nil)

        onStateChange?(.searching)
        // Уже подключённые аксессуары (адаптер воткнули до запуска).
        for acc in manager.connectedAccessories {
            connect(acc)
        }
    }

    func stop() {
        NotificationCenter.default.removeObserver(self)
        closeSession()
        onStateChange?(.idle)
    }

    @objc private func didConnect(_ note: Notification) {
        guard let acc = note.userInfo?[EAAccessoryKey] as? EAAccessory else { return }
        connect(acc)
    }

    @objc private func didDisconnect(_ note: Notification) {
        guard let acc = note.userInfo?[EAAccessoryKey] as? EAAccessory,
              acc == accessory else { return }
        closeSession()
        onStateChange?(.searching)
    }

    private func connect(_ acc: EAAccessory) {
        // Приоритет — известные протоколы, затем любой заявленный.
        let protocols = Self.preferredProtocols.filter { acc.protocolStrings.contains($0) }
            + acc.protocolStrings.filter { !Self.preferredProtocols.contains($0) }

        for proto in protocols {
            guard let s = EASession(accessory: acc, forProtocol: proto) else { continue }
            guard let input = s.inputStream else { continue }
            input.delegate = self
            input.schedule(in: .main, forMode: .common)
            input.open()

            session = s
            accessory = acc
            onStateChange?(.connected(acc.name))
            return
        }

        // Аксессуар есть, но протоколов нет — всё равно показываем его.
        accessory = acc
        onStateChange?(.connected("\(acc.name) (нет EAP-протокола)"))
    }

    private func closeSession() {
        session?.inputStream?.remove(from: .main, forMode: .common)
        session?.inputStream?.close()
        session?.outputStream?.close()
        session = nil
        accessory = nil
        buffer.removeAll()
    }
}

extension AccessoryTransport: StreamDelegate {
    func stream(_ aStream: Stream, handle eventCode: Stream.Event) {
        guard let input = aStream as? InputStream else { return }

        switch Stream.Event(rawValue: eventCode) {
        case .hasBytesAvailable:
            var tmp = [UInt8](repeating: 0, count: 512)
            while input.hasBytesAvailable {
                let read = input.read(&tmp, maxLength: tmp.count)
                if read <= 0 { break }
                buffer.append(contentsOf: tmp.prefix(read))
            }
            // HID-репорт фиксированной длины; декодер сам разбирает буфер.
            if buffer.count >= 8 {
                onData?(buffer)
                // Оставляем «хвост» на случай разрыва репорта между пакетами.
                if buffer.count > 64 { buffer.removeFirst(buffer.count - 64) }
            }

        case .endEncountered, .error:
            closeSession()
            onStateChange?(.searching)

        default:
            break
        }
    }
}

// MARK: - UDP-мост (ESP32 / ПК с OpenTabletDriver)

/// Приём отчётов по UDP на порту 6720 (настраивается).
/// Форматы датаграмм:
///   • JSON: {"x":0.5,"y":0.5,"p":0.8,"tip":true,"eraser":false}
///   • бинарный: сырые HID-байты планшета как есть.
final class NetworkBridgeTransport: TabletTransport {
    var onData: ((Data) -> Void)?
    var onStateChange: ((InputConnectionState) -> Void)?

    private let port: Int
    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    private let queue = DispatchQueue(label: "opentablet.bridge")

    init(port: Int) {
        self.port = port
    }

    func start() {
        onStateChange?(.searching)
        queue.async { [weak self] in self?.openSocket() }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.source?.cancel()
            self.source = nil
            if self.fd >= 0 { close(self.fd); self.fd = -1 }
            self.onStateChange?(.idle)
        }
    }

    private func openSocket() {
        fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else {
            onStateChange?(.failed("socket()"))
            return
        }

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(port).bigEndian
        addr.sin_addr.s_addr = INADDR_ANY

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(self.fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            onStateChange?(.failed("bind() порт \(port)"))
            close(fd); fd = -1
            return
        }

        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        src.setEventHandler { [weak self] in self?.readDatagram() }
        src.resume()
        source = src

        onStateChange?(.connected("UDP :\(port)"))
    }

    private func readDatagram() {
        guard fd >= 0 else { return }
        var buf = [UInt8](repeating: 0, count: 2048)
        let n = buf.withUnsafeMutableBytes { raw -> ssize_t in
            var from = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            return recvfrom(fd, raw.baseAddress, raw.count, 0,
                            withUnsafePointer(to: &from) { p in
                                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { $0 }
                            }, &len)
        }
        guard n > 0 else { return }

        let data = Data(buf.prefix(Int(n)))

        // JSON или бинарный HID?
        if data.first == UInt8(ascii: "{") {
            struct BridgeReport: Decodable {
                var x: Double; var y: Double; var p: Double
                var tip: Bool?; var eraser: Bool?
                var rot: Double?; var tx: Double?; var ty: Double?
                var b1: Bool?; var b2: Bool?; var ring: Bool?
            }
            if let r = try? JSONDecoder().decode(BridgeReport.self, from: data) {
                // Переупаковываем в «наш» бинарный формат, чтобы весь пайплайн
                // был один: [id][flags][ph pl xh xl yh yl]
                var out = Data(capacity: 10)
                let flags: UInt8 = (r.tip ?? true ? 0x01 : 0)
                    | (r.eraser == true ? 0x02 : 0)
                    | (r.b1 == true ? 0x04 : 0)
                    | (r.b2 == true ? 0x08 : 0)
                let pressure = UInt16(min(max(r.p, 0), 1) * 2047)
                // x/y приходят 0...1 → масштабируем в 16 бит.
                let x = UInt16(min(max(r.x, 0), 1) * 32767)
                let y = UInt16(min(max(r.y, 0), 1) * 32767)
                out.append(0x80) // report id «мостовой»
                out.append(flags)
                out.append(UInt8(pressure >> 8)); out.append(UInt8(pressure & 0xFF))
                out.append(UInt8(x >> 8)); out.append(UInt8(x & 0xFF))
                out.append(UInt8(y >> 8)); out.append(UInt8(y & 0xFF))
                onData?(out)
                return
            }
        }

        // Иначе — сырые байты, как с USB.
        onData?(data)
    }
}

// MARK: - Симуляция

/// Генератор отчётов для проверки зон/ориентаций без железа.
final class SimulatedTransport: TabletTransport {
    var onData: ((Data) -> Void)?
    var onStateChange: ((InputConnectionState) -> Void)?

    var speed: Double = 1.0
    private var timer: Timer?
    private var t: Double = 0

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer!, forMode: .common)
        onStateChange?(.connected("Симуляция"))
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        onStateChange?(.idle)
    }

    private func tick() {
        t += (1.0 / 60.0) * speed
        // Фигура Лиссажу + «давление» синусом, касание через каждые 2 секунды.
        let x = 0.5 + 0.4 * sin(t * 1.3)
        let y = 0.5 + 0.4 * sin(t * 1.7 + .pi / 4)
        let p = 0.5 + 0.5 * sin(t * 2.0)
        let down = (t.truncatingRemainder(dividingBy: 2.0)) < 1.6

        var out = Data(capacity: 8)
        let pressure = UInt16(min(max(p, 0), 1) * 2047)
        let xi = UInt16(min(max(x, 0), 1) * 32767)
        let yi = UInt16(min(max(y, 0), 1) * 32767)
        out.append(0x81) // report id симуляции
        out.append(down ? 0x01 : 0x00)
        out.append(UInt8(pressure >> 8)); out.append(UInt8(pressure & 0xFF))
        out.append(UInt8(xi >> 8)); out.append(UInt8(xi & 0xFF))
        out.append(UInt8(yi >> 8)); out.append(UInt8(yi & 0xFF))
        onData?(out)
    }
}
