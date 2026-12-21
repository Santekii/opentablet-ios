import SwiftUI

// MARK: - Настройки

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var orientation: OrientationManager
    @EnvironmentObject var store: ProfileStore
    @EnvironmentObject var input: TabletInputManager

    @State private var newProfileName = ""
    @State private var showCalibrationHelp = false

    var body: some View {
        NavigationView {
            Form {
                // MARK: Ориентации

                Section(header: Text("Ориентации")) {
                    Picker("Режим", selection: Binding(
                        get: { settings.orientationMode },
                        set: {
                            settings.orientationMode = $0
                            orientation.mode = $0
                        }
                    )) {
                        ForEach(OrientationManager.Mode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }

                    Stepper("Сдвиг поворота: \(orientation.mappingRotationSteps * 90)°",
                            value: Binding(
                                get: { settings.orientationOffsetSteps },
                                set: {
                                    settings.orientationOffsetSteps = $0
                                    orientation.offsetSteps = $0
                                }),
                            in: 0...3)

                    Text("Если при повороте телефона штрих уходит на 90° — " +
                         "подкрутите сдвиг. На iPhone 13 mini обычно нужен 0 или 2.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                // MARK: Перо

                Section(header: Text("Перо и ввод")) {
                    HStack {
                        Text("Gamma давления")
                        Slider(value: Binding(
                            get: { settings.pressureGamma },
                            set: { settings.pressureGamma = $0 }), in: 0.3...3.0)
                        Text(String(format: "%.1f", settings.pressureGamma))
                            .font(.caption.monospaced())
                            .frame(width: 32, alignment: .trailing)
                    }

                    HStack {
                        Text("Сглаживание")
                        Slider(value: Binding(
                            get: { settings.smoothing },
                            set: {
                                settings.smoothing = $0
                                input.setSmoothing($0)
                            }), in: 0...0.95)
                        Text(String(format: "%.2f", settings.smoothing))
                            .font(.caption.monospaced())
                            .frame(width: 32, alignment: .trailing)
                    }

                    Toggle("Вибрация при касании пера", isOn: Binding(
                        get: { settings.hapticsOnPenDown },
                        set: { settings.hapticsOnPenDown = $0 }
                    ))

                    Toggle("Коррекция пропорций", isOn: Binding(
                        get: { settings.aspectCorrection },
                        set: { settings.aspectCorrection = $0 }
                    ))

                    Toggle("Подсветка зон на холсте", isOn: Binding(
                        get: { settings.showZonesOverlay },
                        set: { settings.showZonesOverlay = $0 }
                    ))
                }

                // MARK: Профили

                Section(header: Text("Профиль")) {
                    TextField("Имя профиля", text: $newProfileName)

                    Button("Новый профиль") {
                        let name = newProfileName.isEmpty ? "Профиль \(store.profiles.count + 1)" : newProfileName
                        var p = MappingProfile(name: name)
                        p.zones = ZonePreset.fullScreen.makeZones()
                        store.add(p)
                        newProfileName = ""
                    }

                    ForEach(store.profiles, id: \.id) { p in
                        Button {
                            store.currentID = p.id
                        } label: {
                            HStack {
                                Image(systemName: p.id == store.currentID ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(p.id == store.currentID ? .accentColor : .secondary)
                                Text(p.name)
                                Spacer()
                                Text("\(p.zones.count) зон")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        for i in offsets { store.remove(id: store.profiles[i].id) }
                    }
                }

                // MARK: О приложении

                Section(header: Text("OpenTablet")) {
                    InfoRow("Версия", value: "1.0.0 (672)")
                    InfoRow("Устройство", value: deviceModelName())
                    InfoRow("Экран", value: String(
                        format: "%.0f×%.0f pt · %.2f",
                        orientation.safeScreenBounds().width,
                        orientation.safeScreenBounds().height,
                        orientation.screenAspect))

                    Button {
                        showCalibrationHelp = true
                    } label: {
                        Text("Как подключить планшет?")
                    }
                }
            }
            .navigationTitle("Настройки")
            .alert("Подключение планшета", isPresented: $showCalibrationHelp) {
                Button("Понятно", role: .cancel) {}
            } message: {
                Text(
                    """
                    USB: планшет → Lightning/USB-C адаптер (лучше с питанием). \
                    Откройте «Устройство» → источник «USB». Если аксессуар не виден — \
                    используйте UDP-мост.

                    UDP-мост: ESP32 или ПК с OpenTabletDriver шлёт датаграммы на порт 6720:
                    {"x":0.5,"y":0.5,"p":0.8,"tip":true} — координаты 0...1, \
                    давление 0...1. Либо сырые HID-байты.

                    Симуляция: в «Устройство» выберите источник «Симуляция» — \
                    точка будет двигаться по фигуре Лиссажу, удобно проверять зоны.
                    """)
            }
        }
    }

    private func deviceModelName() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        return withUnsafePointer(to: &systemInfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) {
                String(cString: $0)
            }
        }
    }
}
