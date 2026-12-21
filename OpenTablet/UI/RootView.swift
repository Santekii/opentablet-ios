import SwiftUI
import UIKit
import QuartzCore

struct RootView: View {
    @EnvironmentObject var input: TabletInputManager
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var store: ProfileStore
    @EnvironmentObject var orientation: OrientationManager

    var body: some View {
        TabView {
            CanvasTab()
                .tabItem { Label("Холст", systemImage: "pencil.tip") }

            ZoneEditorView()
                .tabItem { Label("Зоны", systemImage: "rectangle.split.2x1") }

            DeviceView()
                .tabItem { Label("Устройство", systemImage: "cpu") }

            SettingsView()
                .tabItem { Label("Настройки", systemImage: "gearshape") }
        }
        .onAppear(perform: syncSettings)
        .onChange(of: settings.inputSourceRaw) { _ in syncSettings() }
        .onChange(of: settings.udpPortRaw) { _ in syncSettings() }
        .onChange(of: settings.simulatedSpeedRaw) { _ in syncSettings() }
        .onChange(of: settings.smoothingRaw) { _ in syncSettings() }
    }

    private func syncSettings() {
        input.source = settings.inputSource
        input.udpPort = settings.udpPort
        input.simulatedSpeed = settings.simulatedSpeed
        input.setSmoothing(settings.smoothing)
    }
}

// MARK: - Вкладка «Холст»

struct CanvasTab: View {
    @EnvironmentObject var input: TabletInputManager
    @EnvironmentObject var store: ProfileStore
    @EnvironmentObject var orientation: OrientationManager
    @EnvironmentObject var settings: AppSettings

    @State private var strokes: [Stroke] = []
    @State private var currentStroke: Stroke?
    @State private var mapper = ZoneMapper()
    @State private var colorIndex = 0
    @State private var hapticsGenerator = UIImpactFeedbackGenerator(style: .light)

    private let palette: [Color] = [.black, .red, .blue, .green, .orange, .purple]

    var body: some View {
        CanvasView(
            strokes: strokes + (currentStroke.map { [$0] } ?? []),
            zonesOverlay: settings.showZonesOverlay ? store.current.zones.filter(\.enabled) : [],
            overlayBounds: bounds
        )
        .background(Color(.systemBackground))
        .gesture(drawGesture)
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                // Палитра
                Menu {
                    ForEach(Array(palette.enumerated()), id: \.offset) { i, c in
                        Button { colorIndex = i } label: {
                            HStack {
                                Circle().fill(c).frame(width: 14, height: 14)
                                Text(colorName(i))
                            }
                        }
                    }
                } label: {
                    Image(systemName: "paintpalette")
                }

                Spacer()

                Button {
                    strokes.removeAll()
                    currentStroke = nil
                } label: {
                    Image(systemName: "trash")
                }

                Button {
                    exportPNG()
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
            }
        }
        .onAppear {
            mapper.globalRotationSteps = orientation.mappingRotationSteps
            mapper.aspectCorrectionEnabled = settings.aspectCorrection

            // Вибрация при опускании пера (13 mini: Taptic Engine).
            input.onPenDown = { [weak generator = hapticsGenerator] in
                guard settings.hapticsOnPenDown else { return }
                generator?.impactOccurred()
            }
        }
        .onChange(of: orientation.interfaceOrientation) { _ in
            mapper.globalRotationSteps = orientation.mappingRotationSteps
            mapper.reset()
        }
        .onChange(of: orientation.mode.rawValue) { _ in
            mapper.globalRotationSteps = orientation.mappingRotationSteps
            mapper.reset()
        }
        // Приём от планшета: каждый новый отчёт → точка штриха.
        .onChange(of: input.latest) { report in
            guard let r = report else { return }
            if r.isDown {
                appendPoint(CGPoint(x: r.x, y: r.y), pressure: r.pressure, eraser: r.eraser)
            } else {
                endStroke() // перо поднялось — фиксируем штрих
            }
        }
    }

    private func colorName(_ i: Int) -> String {
        ["Чёрный", "Красный", "Синий", "Зелёный", "Оранжевый", "Фиолетовый"][i]
    }

    // MARK: Жесты (палец — фолбэк, когда планшета нет)

    private var bounds: CGRect {
        orientation.safeScreenBounds()
    }

    private var drawGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard !isTabletActive else { return } // планшет рисует сам
                let p = CGPoint(
                    x: value.location.x / bounds.width,
                    y: value.location.y / bounds.height)
                appendPoint(p, pressure: 1.0, eraser: false)
            }
            .onEnded { _ in endStroke() }
    }

    /// Планшет «живой», если отчёты приходят реже чем раз в полсекунды.
    private var isTabletActive: Bool {
        guard let r = input.latest else { return false }
        return CACurrentMediaTime() - r.timestamp < 0.5
    }

    // MARK: Приём от планшета

    private func appendPoint(_ p: CGPoint, pressure: Double, eraser: Bool) {
        let profile = store.current
        guard let result = mapper.map(
            TabletReport(x: p.x, y: p.y, pressure: pressure),
            profile: profile
        ) else { return }

        if currentStroke == nil || eraser != currentStroke?.eraser {
            endStroke()
            guard !eraser else {
                // Ластик — отдельный «штрих» цветом фона.
                currentStroke = Stroke(points: [result.point], pressures: [pressure],
                                       color: Color(.systemBackground), eraser: true)
                return
            }
            currentStroke = Stroke(points: [result.point], pressures: [pressure],
                                   color: palette[colorIndex], eraser: false)
        }

        currentStroke?.points.append(result.point)
        currentStroke?.pressures.append(pressure)
    }

    private func endStroke() {
        if let s = currentStroke, !s.points.isEmpty {
            strokes.append(s)
        }
        currentStroke = nil
    }

    // MARK: Экспорт

    private func exportPNG() {
        endStroke()
        guard let image = StrokeRenderer.render(strokes: strokes, size: bounds.size) else { return }
        let controller = UIActivityViewController(
            activityItems: [image], applicationActivities: nil)
        keyWindow()?.rootViewController?.present(controller, animated: true)
    }

    private func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.windows.first(where: { $0.isKeyWindow })
    }
}

// MARK: - Штрих

struct Stroke {
    var points: [CGPoint]      // нормализованные 0...1
    var pressures: [Double]
    var color: Color
    var eraser: Bool = false
}

/// Рендер штрихов в UIImage (для экспорта PNG).
enum StrokeRenderer {
    static func render(strokes: [Stroke], size: CGSize) -> UIImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3 // Retina ×3 как у 13 mini
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        return renderer.image { ctx in
            UIColor.systemBackground.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))

            for stroke in strokes {
                guard stroke.points.count > 1 else { continue }
                let cg = stroke.color.cgColor

                for i in 1..<stroke.points.count {
                    let a = stroke.points[i - 1]
                    let b = stroke.points[i]
                    let p = (stroke.pressures[min(i, stroke.pressures.count - 1)] +
                             stroke.pressures[max(i - 1, 0)]) / 2

                    let path = UIBezierPath()
                    path.move(to: CGPoint(x: a.x * size.width, y: a.y * size.height))
                    path.addLine(to: CGPoint(x: b.x * size.width, y: b.y * size.height))
                    path.lineWidth = CGFloat(1 + 7 * p) * (size.width / 360)
                    path.lineCapStyle = .round

                    cg.setStroke()
                    path.stroke()
                }
            }
        }
    }
}
