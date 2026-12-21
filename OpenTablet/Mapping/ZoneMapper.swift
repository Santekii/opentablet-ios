import CoreGraphics
import Foundation

/// Результат маппинга одной точки.
struct ZoneMappingResult {
    /// Точка в нормализованных координатах экрана (0...1, y вниз).
    var point: CGPoint
    /// Зона, в которую попала точка (или nil — вне всех зон).
    var zoneID: UUID?
}

/// Маппит отчёты планшета → экран через зоны профиля с учётом ориентаций.
final class ZoneMapper {

    private var relativeState: [UUID: CGPoint] = [:]
    private var lastRaw: CGPoint?

    /// Сброс относительных позиций (при смене профиля/зоны).
    func reset() {
        relativeState.removeAll()
        lastRaw = nil
    }

    /// Глобальный поворот всего маппинга от OrientationManager (шаги 0...3).
    var globalRotationSteps: Int = 0

    /// Коррекция пропорций: если включена, sourceRect нормализуется по
    /// соотношению сторон планшета и экрана.
    var aspectCorrectionEnabled: Bool = false
    /// Соотношение сторон активной области планшета (w/h), для коррекции.
    var tabletAspect: CGFloat = 16.0 / 9.0

    // MARK: Основной вход

    func map(_ report: TabletReport, profile: MappingProfile) -> ZoneMappingResult? {
        guard let p = applyGlobalRotation(CGPoint(x: report.x, y: report.y)) else { return nil }

        for zone in profile.zones where zone.enabled {
            // Принадлежит ли точка source-участку зоны?
            guard contains(p, zone.transform.sourceRect) || !zone.transform.clipSource else { continue }

            var transform = zone.transform
            if aspectCorrectionEnabled {
                transform = correctAspect(transform, screenAspect: 1.0) // экран нормализован — 1:1
            }

            switch transform.mode {
            case .absolute:
                guard let mapped = transform.mapNormalized(p) else { continue }
                return ZoneMappingResult(point: mapped, zoneID: zone.id)

            case .relative:
                // Дельта от предыдущей сырой точки × чувствительность.
                let prev = lastRaw ?? p
                var pos = relativeState[zone.id] ?? CGPoint(
                    x: transform.targetRect.midX, y: transform.targetRect.midY)

                let dx = (p.x - prev.x) * transform.sensitivityX
                let dy = (p.y - prev.y) * transform.sensitivityY

                pos.x += dx
                pos.y += dy

                // Ограничиваем пределами зоны-цели.
                let tr = transform.targetRect
                pos.x = min(max(pos.x, tr.minX), tr.maxX)
                pos.y = min(max(pos.y, tr.minY), tr.maxY)

                relativeState[zone.id] = pos
                lastRaw = p
                return ZoneMappingResult(point: pos, zoneID: zone.id)
            }
        }

        lastRaw = p
        return nil
    }

    // MARK: Вспомогательное

    /// Поворот точки вокруг центра экрана на globalRotationSteps × 90°.
    private func applyGlobalRotation(_ p: CGPoint) -> CGPoint? {
        switch ((globalRotationSteps % 4) + 4) % 4 {
        case 1: return CGPoint(x: 1 - p.y, y: p.x)
        case 2: return CGPoint(x: 1 - p.x, y: 1 - p.y)
        case 3: return CGPoint(x: p.y, y: 1 - p.x)
        default: return p
        }
    }

    private func contains(_ p: CGPoint, _ rect: CGRect) -> Bool {
        p.x >= rect.minX && p.x <= rect.maxX &&
        p.y >= rect.minY && p.y <= rect.maxY
    }

    /// Коррекция пропорций: подгоняем sourceRect так, чтобы при маппинге
    /// в targetRect круг на планшете оставался кругом на экране.
    private func correctAspect(_ transform: AreaTransform, screenAspect: CGFloat) -> AreaTransform {
        var t = transform
        let srcAspect = t.sourceRect.width / max(t.sourceRect.height, 0.0001)
        let tgtAspect = t.targetRect.width / max(t.targetRect.height, 0.0001)

        // Приводим источник к пропорциям цели (вписываем с центром).
        if srcAspect > tgtAspect {
            // Источник шире — обрезаем по горизонтали.
            let newW = t.sourceRect.height * tgtAspect
            let dx = (t.sourceRect.width - newW) / 2
            t.sourceRect.origin.x += dx
            t.sourceRect.size.width = newW
        } else if srcAspect < tgtAspect {
            // Источник уже — обрезаем по вертикали.
            let newH = t.sourceRect.width / tgtAspect
            let dy = (t.sourceRect.height - newH) / 2
            t.sourceRect.origin.y += dy
            t.sourceRect.size.height = newH
        }
        return t
    }

    /// Пункты экрана из нормализованной точки.
    func toScreenPoints(_ normalized: CGPoint, bounds: CGRect) -> CGPoint {
        CGPoint(x: bounds.minX + normalized.x * bounds.width,
                y: bounds.minY + normalized.y * bounds.height)
    }
}
