import SwiftUI

/// Холст: рисует штрихи (нормализованные координаты) и подсветку зон.
struct CanvasView: View {
    let strokes: [Stroke]
    var zonesOverlay: [MappingZone] = []
    var overlayBounds: CGRect = .zero

    var body: some View {
        GeometryReader { geo in
            Canvas { context, size in
                // Зоны-подложка.
                if !zonesOverlay.isEmpty {
                    for (i, zone) in zonesOverlay.enumerated() {
                        let r = CGRect(
                            x: zone.transform.targetRect.minX * size.width,
                            y: zone.transform.targetRect.minY * size.height,
                            width: zone.transform.targetRect.width * size.width,
                            height: zone.transform.targetRect.height * size.height)

                        let hue = Double(i) * 0.61803398875.truncatingRemainder(dividingBy: 1)
                        context.fill(
                            Path(r),
                            with: .color(Color(hue: hue, saturation: 0.7, brightness: 0.9).opacity(0.12)))
                        context.stroke(
                            Path(r),
                            with: .color(Color(hue: hue, saturation: 0.7, brightness: 0.8).opacity(0.5)),
                            lineWidth: 1)

                        if zone.transform.targetRect != CGRect(x: 0, y: 0, width: 1, height: 1) {
                            context.draw(
                                Text(zone.name).font(.caption2).foregroundColor(.secondary),
                                at: CGPoint(x: r.midX, y: r.minY + 10))
                        }
                    }
                }

                // Штрихи.
                for stroke in strokes {
                    guard stroke.points.count > 1 else { continue }

                    for i in 1..<stroke.points.count {
                        let a = stroke.points[i - 1]
                        let b = stroke.points[i]
                        let p = (stroke.pressures[min(i, stroke.pressures.count - 1)] +
                                 stroke.pressures[max(i - 1, 0)]) / 2

                        var path = Path()
                        path.move(to: CGPoint(x: a.x * size.width, y: a.y * size.height))
                        path.addLine(to: CGPoint(x: b.x * size.width, y: b.y * size.height))

                        context.stroke(
                            path,
                            with: .color(stroke.color),
                            style: StrokeStyle(lineWidth: CGFloat(1 + 7 * p) * (size.width / 360),
                                               lineCap: .round,
                                               lineJoin: .round))
                    }
                }
            }
        }
    }
}
