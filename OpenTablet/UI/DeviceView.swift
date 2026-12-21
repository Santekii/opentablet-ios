import SwiftUI

// MARK: - Устройство: статус, живые координаты, мост, симуляция

struct DeviceView: View {
    @EnvironmentObject var input: TabletInputManager
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var orientation: OrientationManager

    @State private var capturing = false
    @State private var captureMin = CGPoint(x: 1, y: 1)
    @State private var captureMax = CGPoint(x: 0, y: 0)

    var body: some View {
        NavigationView {
            List {
                Section("Подключение") {
                    HStack {
                        Circle()
                            .fill(stateColor)
                            .frame(width: 10, height: 10)
                        Text(input.state.label)
                        Spacer()
                        Text(String(format: "%.0 Hz", input.reportRate))
                            .font(.caption.monospaced())
                            .foregroundColor(.secondary)
                    }

                    Picker("Источник", selection: Binding(
                        get: { settings.inputSource },
                        set: { settings.inputSource = $0 }
                    )) {
                        ForEach(InputSource.allCases, id: \.self) { src in
                            Text(src.title).tag(src)
                        }
                    }

                    if settings.inputSource == .bridge || settings.inputSource == .auto {
                        HStack {
                            Text("UDP-порт")
                            Spacer()
                            TextField("6720", value: $settings.udpPortRaw, format: .number)
                                .keyboardType(.numberPad)
                                .frame(width: 80)
                                .multilineTextAlignment(.trailing)
                        }
                    }

                    if settings.inputSource == .simulated {
                        HStack {
                            Text("Скорость")
                            Slider(value: $settings.simulatedSpeedRaw, in: 0.1...3.0)
                            Text(String(format: "%.1f×", settings.simulatedSpeed))
                                .font(.caption.monospaced())
                        }
                    }
                }

                Section("Живые данные") {
                    if let r = input.latest {
                        InfoRow("X", value: String(format: "%.4f", r.x))
                        InfoRow("Y", value: String(format: "%.4f", r.y))
                        InfoRow("Давление", value: String(format: "%.2f", r.pressure))
                        InfoRow("Декодер", value: r.decoderName)
                        InfoRow("Report ID", value: String(format: "0x%02X", r.reportID))

                        HStack(spacing: 14) {
                            flagChip("✒️", on: r.tipSwitch)
                            flagChip("🧽", on: r.eraser)
                            flagChip("B1", on: r.barrelButton1)
                            flagChip("B2", on: r.barrelButton2)
                            if let tx = r.tiltX {
                                flagChip(String(format: "∠%.0f°", tx), on: true)
                            }
                        }
                        .font(.caption)
                    } else {
                        Text("Нет данных — подключите планшет или включите симуляцию")
                            .font(.callout)
                            .foregroundColor(.secondary)
                    }
                }

                Section("Ориентация") {
                    InfoRow("Телефон", value: deviceOrientationName(orientation.deviceOrientation))
                    InfoRow("Интерфейс", value: interfaceName(orientation.interfaceOrientation))
                    InfoRow("Поворот маппинга", value: "\(orientation.mappingRotationSteps * 90)°")
                    InfoRow("Рабочая область", value: String(
                        format: "%.0f×%.0f pt",
                        orientation.safeScreenBounds().width,
                        orientation.safeScreenBounds().height))
                }

                Section {
                    Button(capturing ? "Остановить захват" : "Захватить активную область") {
                        if capturing { finishCapture() } else { startCapture() }
                    }
                    .disabled(input.latest == nil && !capturing)

                    if let cal = input.calibration, cal != CalibrationData.identity {
                        Button("Сбросить калибровку", role: .destructive) {
                            input.calibration = nil
                        }
                    }
                } header: {
                    Text("Калибровка области")
                } footer: {
                    Text("Ведите пером по всем 4 углам планшета, затем нажмите «Захватить». " +
                         "Сырые координаты дигитайзера маппятся в активную область (как Area в OTD).")
                }
            }
            .navigationTitle("Устройство")
        }
        // Захват: копим экстремумы сырых координат, пока идёт захват.
        .onChange(of: input.rawPoint) { point in
            guard capturing, let p = point else { return }
            captureMin.x = min(captureMin.x, p.x)
            captureMin.y = min(captureMin.y, p.y)
            captureMax.x = max(captureMax.x, p.x)
            captureMax.y = max(captureMax.y, p.y)
        }
    }

    // MARK: Состояния

    private var stateColor: Color {
        switch input.state {
        case .connected: return .green
        case .searching: return .orange
        case .failed: return .red
        case .idle: return .gray
        }
    }

    private func flagChip(_ text: String, on: Bool) -> some View {
        Text(text)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(on ? Color.accentColor.opacity(0.2) : Color(.secondarySystemBackground))
            .cornerRadius(4)
    }

    private func deviceOrientationName(_ o: UIDeviceOrientation) -> String {
        switch o {
        case .portrait: return "Портрет"
        case .landscapeLeft: return "Ландшафт (←)"
        case .landscapeRight: return "Ландшафт (→)"
        case .faceUp: return "Лицом вверх"
        case .faceDown: return "Лицом вниз"
        default: return "—"
        }
    }

    private func interfaceName(_ o: UIInterfaceOrientation) -> String {
        switch o {
        case .portrait: return "Портрет"
        case .landscapeLeft: return "Ландшафт (←)"
        case .landscapeRight: return "Ландшафт (→)"
        default: return "—"
        }
    }

    // MARK: Захват области

    private func startCapture() {
        capturing = true
        captureMin = CGPoint(x: 1, y: 1)
        captureMax = CGPoint(x: 0, y: 0)
    }

    private func finishCapture() {
        capturing = false
        guard captureMax.x > captureMin.x, captureMax.y > captureMin.y else { return }
        input.calibration = CalibrationData(corners: [
            CGPoint(x: captureMin.x, y: captureMin.y),               // TL
            CGPoint(x: captureMax.x, y: captureMin.y),               // TR
            CGPoint(x: captureMax.x, y: captureMax.y),               // BR
            CGPoint(x: captureMin.x, y: captureMax.y),               // BL
        ])
    }
}
