import SwiftUI

// MARK: - Редактор зон

/// Превью экрана (пропорции 13 mini) с перетаскиваемыми зонами.
struct ZoneEditorView: View {
    @EnvironmentObject var store: ProfileStore
    @EnvironmentObject var orientation: OrientationManager
    @EnvironmentObject var settings: AppSettings

    @State private var selectedZoneID: UUID?
    @State private var draggingZoneID: UUID?
    @State private var resizingZoneID: UUID?
    @State private var dragStart: CGRect?
    @State private var showPresets = false

    private var profile: Binding<MappingProfile> {
        Binding(
            get: { store.current },
            set: { store.current = $0 }
        )
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 12) {
                preview
                    .padding(.horizontal)

                zoneList

                Divider()

                presetBar
            }
            .navigationTitle("Зоны")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(store.current.name).font(.headline)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        ForEach(ZonePreset.allCases, id: \.self) { preset in
                            Button(preset.rawValue) {
                                var p = store.current
                                p.zones = preset.makeZones()
                                store.current = p
                                selectedZoneID = nil
                            }
                        }
                    } label: {
                        Image(systemName: "square.grid.2x2")
                    }
                }
            }
            .sheet(item: $selectedZoneBinding) { zone in
                ZoneSettingsSheet(zone: zone)
            }
        }
    }

    // MARK: Превью

    private var preview: some View {
        GeometryReader { geo in
            // Пропорции экрана 13 mini: 360×780 pt.
            let aspect: CGFloat = 360.0 / 780.0
            let w = min(geo.size.width, geo.size.height * aspect)
            let h = w / aspect
            let origin = CGPoint(x: (geo.size.width - w) / 2, y: (geo.size.height - h) / 2)

            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(.secondarySystemBackground))
                    .frame(width: w, height: h)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(.separator, lineWidth: 1))

                ForEach(Array(store.current.zones.enumerated()), id: \.element.id) { index, zone in
                    let r = CGRect(
                        x: origin.x + zone.transform.targetRect.minX * w,
                        y: origin.y + zone.transform.targetRect.minY * h,
                        width: zone.transform.targetRect.width * w,
                        height: zone.transform.targetRect.height * h)

                    ZoneShape(rect: r, index: index, selected: zone.id == selectedZoneID)
                        .gesture(zoneDragGesture(index))

                    // Ручка изменения размера.
                    if zone.id == selectedZoneID {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 22, height: 22)
                            .overlay(Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 10)).foregroundColor(.white))
                            .position(x: r.maxX, y: r.maxY)
                            .gesture(resizeGesture(index))
                    }
                }

                // Метка ориентации.
                VStack {
                    Spacer()
                    Text(orientationLabel)
                        .font(.caption2.monospaced())
                        .foregroundColor(.secondary)
                        .padding(4)
                }
            }
        }
        .frame(height: 380)
    }

    private var orientationLabel: String {
        let steps = orientation.mappingRotationSteps
        let names = ["0°", "90°", "180°", "270°"]
        return "Поворот маппинга: \(names[steps]) · \(orientation.mode.title)"
    }

    // MARK: Жесты

    private func zoneDragGesture(_ index: Int) -> some Gesture {
        DragGesture()
            .onChanged { value in
                guard let geo = previewSize else { return }
                var z = store.current.zones[index]
                let dx = value.translation.width / geo.w
                let dy = value.translation.height / geo.h

                if dragStart == nil { dragStart = z.transform.targetRect }
                guard let start = dragStart else { return }

                var r = start
                r.origin.x = min(max(start.origin.x + dx, 0), 1 - r.width)
                r.origin.y = min(max(start.origin.y + dy, 0), 1 - r.height)
                z.transform.targetRect = r

                var p = store.current
                p.zones[index] = z
                store.current = p
            }
            .onEnded { _ in dragStart = nil; draggingZoneID = nil }
    }

    private func resizeGesture(_ index: Int) -> some Gesture {
        DragGesture()
            .onChanged { value in
                guard let geo = previewSize else { return }
                var z = store.current.zones[index]
                if dragStart == nil { dragStart = z.transform.targetRect }
                guard let start = dragStart else { return }

                let dx = value.translation.width / geo.w
                let dy = value.translation.height / geo.h

                var r = start
                r.size.width = min(max(start.size.width + dx, 0.05), 1 - r.origin.x)
                r.size.height = min(max(start.size.height + dy, 0.05), 1 - r.origin.y)
                z.transform.targetRect = r

                var p = store.current
                p.zones[index] = z
                store.current = p
            }
            .onEnded { _ in dragStart = nil; resizingZoneID = nil }
    }

    private var previewSize: (w: CGFloat, h: CGFloat)? {
        // Приблизительные размеры превью (высота фиксирована 380).
        let aspect: CGFloat = 360.0 / 780.0
        let h: CGFloat = 380
        let w = h * aspect
        return (w, h)
    }

    // MARK: Список зон

    private var zoneList: some View {
        List {
            ForEach(Array(store.current.zones.enumerated()), id: \.element.id) { index, zone in
                ZoneRow(zone: zone, index: index)
                    .contentShape(Rectangle())
                    .onTapGesture { selectedZoneID = zone.id }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            var p = store.current
                            p.zones.remove(at: index)
                            store.current = p
                        } label: { Label("Удалить", systemImage: "trash") }

                        Button {
                            var p = store.current
                            var copy = zone
                            copy.id = UUID()
                            copy.name = zone.name + " (копия)"
                            p.zones.append(copy)
                            store.current = p
                        } label: { Label("Дублировать", systemImage: "plus.square.on.square") }
                    }
            }

            Button {
                var p = store.current
                let z = MappingZone(name: "Зона \(p.zones.count + 1)")
                p.zones.append(z)
                store.current = p
                selectedZoneID = z.id
            } label: {
                Label("Добавить зону", systemImage: "plus.circle")
            }
        }
        .listStyle(.insetGrouped)
    }

    private var presetBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(ZonePreset.allCases, id: \.self) { preset in
                    Button(preset.rawValue) {
                        var p = store.current
                        p.zones = preset.makeZones()
                        store.current = p
                        selectedZoneID = nil
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal)
        }
    }

    // MARK: Sheet настройки зоны

    private var selectedZoneBinding: Binding<MappingZone?> {
        Binding(
            get: {
                guard let id = selectedZoneID else { return nil }
                return store.current.zones.first(where: { $0.id == id })
            },
            set: { newValue in
                guard let zone = newValue,
                      let idx = store.current.zones.firstIndex(where: { $0.id == zone.id }) else { return }
                var p = store.current
                p.zones[idx] = zone
                store.current = p
            }
        )
    }
}

// MARK: - Подкомпоненты

struct ZoneShape: View {
    let rect: CGRect
    let index: Int
    let selected: Bool

    var body: some View {
        let hue = Double(index) * 0.61803398875.truncatingRemainder(dividingBy: 1)
        RoundedRectangle(cornerRadius: 4)
            .fill(Color(hue: hue, saturation: 0.7, brightness: 0.9).opacity(selected ? 0.25 : 0.15))
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(
                        Color(hue: hue, saturation: 0.8, brightness: 0.8),
                        lineWidth: selected ? 2 : 1))
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
    }
}

struct ZoneRow: View {
    let zone: MappingZone
    let index: Int
    @EnvironmentObject var store: ProfileStore

    var body: some View {
        HStack {
            Circle()
                .fill(Color(hue: Double(index) * 0.61803398875.truncatingRemainder(dividingBy: 1),
                            saturation: 0.7, brightness: 0.9))
                .frame(width: 12, height: 12)

            VStack(alignment: .leading, spacing: 2) {
                Text(zone.name).font(.body)
                Text("\(Int(zone.transform.targetRect.width * 100))×\(Int(zone.transform.targetRect.height * 100))% · \(zone.transform.mode.title)")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            Toggle("", isOn: Binding(
                get: { zone.enabled },
                set: { newValue in
                    guard let idx = store.current.zones.firstIndex(where: { $0.id == zone.id }) else { return }
                    var p = store.current
                    p.zones[idx].enabled = newValue
                    store.current = p
                }
            ))
            .labelsHidden()
        }
        .padding(.vertical, 2)
    }
}

struct ZoneSettingsSheet: View {
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var store: ProfileStore
    let zone: MappingZone
    @State private var draft: AreaTransform
    @State private var name: String

    init(zone: MappingZone) {
        self.zone = zone
        _draft = State(initialValue: zone.transform)
        _name = State(initialValue: zone.name)
    }

    private func save() {
        guard let idx = store.current.zones.firstIndex(where: { $0.id == zone.id }) else { return }
        var p = store.current
        p.zones[idx].transform = draft
        p.zones[idx].name = name.isEmpty ? zone.name : name
        store.current = p
    }

    var body: some View {
        NavigationView {
            Form {
                Section("Зона") {
                    TextField("Имя", text: $name)
                }

                Section("Участок планшета (source)") {
                    rectEditor("X", value: $draft.sourceRect.origin.x)
                    rectEditor("Y", value: $draft.sourceRect.origin.y)
                    rectEditor("Ширина", value: $draft.sourceRect.size.width, min: 0.05)
                    rectEditor("Высота", value: $draft.sourceRect.size.height, min: 0.05)
                }

                Section("Участок экрана (target)") {
                    rectEditor("X", value: $draft.targetRect.origin.x)
                    rectEditor("Y", value: $draft.targetRect.origin.y)
                    rectEditor("Ширина", value: $draft.targetRect.size.width, min: 0.05)
                    rectEditor("Высота", value: $draft.targetRect.size.height, min: 0.05)
                }

                Section("Преобразование") {
                    Picker("Поворот", selection: $draft.rotationDegrees) {
                        Text("0°").tag(0)
                        Text("90°").tag(90)
                        Text("180°").tag(180)
                        Text("270°").tag(270)
                    }
                    Toggle("Отражить X", isOn: $draft.flipX)
                    Toggle("Отражить Y", isOn: $draft.flipY)
                    Toggle("Обрезать по source", isOn: $draft.clipSource)
                }

                Section("Вывод") {
                    Picker("Режим", selection: $draft.mode) {
                        ForEach(OutputMode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    if draft.mode == .relative {
                        sensitivityEditor("Чувствительность X", value: $draft.sensitivityX)
                        sensitivityEditor("Чувствительность Y", value: $draft.sensitivityY)
                    }
                }
            }
            .navigationTitle(zone.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { save(); dismiss() }
                }
            }
        }
    }

    private func rectEditor(_ label: String, value: Binding<CGFloat>, min lo: CGFloat = 0) -> some View {
        HStack {
            Text(label)
            Slider(value: value, in: lo...1)
            Text(String(format: "%.2f", value.wrappedValue))
                .font(.caption.monospaced())
                .frame(width: 40, alignment: .trailing)
        }
    }

    private func sensitivityEditor(_ label: String, value: Binding<Double>) -> some View {
        HStack {
            Text(label)
            Slider(value: value, in: 0.1...5.0)
            Text(String(format: "%.1f×", value.wrappedValue))
                .font(.caption.monospaced())
                .frame(width: 40, alignment: .trailing)
        }
    }
}
