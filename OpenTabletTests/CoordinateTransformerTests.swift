import CoreGraphics
import XCTest
@testable import OpenTablet

/// Тесты преобразования координат: повороты, отражения, зоны, ориентации.
final class CoordinateTransformerTests: XCTestCase {

    // MARK: AreaTransform — базовый маппинг

    func testIdentityMapsUnitSquareToUnitSquare() {
        let t = AreaTransform()
        XCTAssertEqual(t.mapNormalized(CGPoint(x: 0, y: 0))?.x ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(t.mapNormalized(CGPoint(x: 1, y: 1))?.y ?? -1, 1, accuracy: 1e-9)
        XCTAssertEqual(t.mapNormalized(CGPoint(x: 0.5, y: 0.25))?.x ?? -1, 0.5, accuracy: 1e-9)
    }

    func testSourceSubRectScalesToTarget() {
        // Левая половина планшета → правая половина экрана.
        var t = AreaTransform()
        t.sourceRect = CGRect(x: 0, y: 0, width: 0.5, height: 1)
        t.targetRect = CGRect(x: 0.5, y: 0, width: 0.5, height: 1)

        let p = t.mapNormalized(CGPoint(x: 0, y: 0))
        XCTAssertEqual(p?.x ?? -1, 0.5, accuracy: 1e-9)

        let q = t.mapNormalized(CGPoint(x: 0.5, y: 1))
        XCTAssertEqual(q?.x ?? -1, 1.0, accuracy: 1e-9)
    }

    // MARK: Повороты на кратные 90°

    func testRotation90Clockwise() {
        var t = AreaTransform()
        t.rotationDegrees = 90
        // Верхний центр → правый центр.
        let p = t.mapNormalized(CGPoint(x: 0.5, y: 0))!
        XCTAssertEqual(p.x, 1.0, accuracy: 1e-9)
        XCTAssertEqual(p.y, 0.5, accuracy: 1e-9)
    }

    func testRotation180() {
        var t = AreaTransform()
        t.rotationDegrees = 180
        let p = t.mapNormalized(CGPoint(x: 0.25, y: 0.25))!
        XCTAssertEqual(p.x, 0.75, accuracy: 1e-9)
        XCTAssertEqual(p.y, 0.75, accuracy: 1e-9)
    }

    func testRotation270Clockwise() {
        var t = AreaTransform()
        t.rotationDegrees = 270
        // Верхний центр → левый центр.
        let p = t.mapNormalized(CGPoint(x: 0.5, y: 0))!
        XCTAssertEqual(p.x, 0.0, accuracy: 1e-9)
        XCTAssertEqual(p.y, 0.5, accuracy: 1e-9)
    }

    func testRotationIsReversible() {
        var t = AreaTransform()
        t.rotationDegrees = 90
        let p = CGPoint(x: 0.3, y: 0.7)
        guard let rotated = t.mapNormalized(p) else { return XCTFail("nil") }

        var back = AreaTransform()
        back.rotationDegrees = 270
        let restored = back.mapNormalized(rotated)!
        XCTAssertEqual(restored.x, p.x, accuracy: 1e-9)
        XCTAssertEqual(restored.y, p.y, accuracy: 1e-9)
    }

    // MARK: Отражения

    func testFlipX() {
        var t = AreaTransform()
        t.flipX = true
        let p = t.mapNormalized(CGPoint(x: 0.2, y: 0.5))!
        XCTAssertEqual(p.x, 0.8, accuracy: 1e-9)
    }

    func testFlipXY() {
        var t = AreaTransform()
        t.flipX = true
        t.flipY = true
        let p = t.mapNormalized(CGPoint(x: 0.2, y: 0.3))!
        XCTAssertEqual(p.x, 0.8, accuracy: 1e-9)
        XCTAssertEqual(p.y, 0.7, accuracy: 1e-9)
    }

    // MARK: Обрезка по sourceRect

    func testClipSourceRejectsOutside() {
        var t = AreaTransform()
        t.sourceRect = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        t.clipSource = true

        XCTAssertNil(t.mapNormalized(CGPoint(x: 0.1, y: 0.5)))   // слева от зоны
        XCTAssertNotNil(t.mapNormalized(CGPoint(x: 0.5, y: 0.5))) // внутри
    }

    func testNoClipSourceClamps() {
        var t = AreaTransform()
        t.sourceRect = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        t.clipSource = false

        let p = t.mapNormalized(CGPoint(x: 0.0, y: 0.5))!
        XCTAssertEqual(p.x, 0.0, accuracy: 1e-9) // прижато к левому краю target
    }

    // MARK: ZoneMapper + ориентации

    func testZoneMapperPicksCorrectZone() {
        let mapper = ZoneMapper()
        var profile = MappingProfile(name: "test")
        profile.zones = ZonePreset.splitLR.makeZones()

        let left = TabletReport(x: 0.2, y: 0.5, pressure: 1)
        let right = TabletReport(x: 0.8, y: 0.5, pressure: 1)

        let rl = mapper.map(left, profile: profile)!
        let rr = mapper.map(right, profile: profile)!

        XCTAssertEqual(rl.zoneID, profile.zones[0].id)
        XCTAssertEqual(rr.zoneID, profile.zones[1].id)
        XCTAssertLessThan(rl.point.x, 0.5)
        XCTAssertGreaterThan(rr.point.x, 0.5)
    }

    func testGlobalRotation90RotatesWholeMapping() {
        let mapper = ZoneMapper()
        mapper.globalRotationSteps = 1
        var profile = MappingProfile(name: "test")
        profile.zones = [.fullScreen]

        // Точка (0.5, 0) после поворота на 90° должна стать (1, 0.5).
        let r = mapper.map(TabletReport(x: 0.5, y: 0, pressure: 1), profile: profile)!
        XCTAssertEqual(r.point.x, 1.0, accuracy: 1e-9)
        XCTAssertEqual(r.point.y, 0.5, accuracy: 1e-9)
    }

    func testRelativeModeAccumulates() {
        let mapper = ZoneMapper()
        var profile = MappingProfile(name: "test")
        var zone = MappingZone.fullScreen
        zone.transform.mode = .relative
        zone.transform.sensitivityX = 2.0
        zone.transform.sensitivityY = 2.0
        profile.zones = [zone]

        let start = mapper.map(TabletReport(x: 0.5, y: 0.5, pressure: 1), profile: profile)!
        XCTAssertEqual(start.point.x, 0.5, accuracy: 1e-9) // старт в центре target

        let moved = mapper.map(TabletReport(x: 0.6, y: 0.5, pressure: 1), profile: profile)!
        XCTAssertEqual(moved.point.x, 0.7, accuracy: 1e-9) // +0.1 × 2.0
    }

    // MARK: Калибровка по 4 углам

    func testCalibrationIdentity() {
        let cal = CalibrationData.identity
        let p = cal.apply(to: CGPoint(x: 0.5, y: 0.3))!
        XCTAssertEqual(p.x, 0.5, accuracy: 1e-6)
        XCTAssertEqual(p.y, 0.3, accuracy: 1e-6)
    }

    func testCalibrationShiftedArea() {
        // Активная область — центральный квадрат дигитайзера.
        let cal = CalibrationData(corners: [
            CGPoint(x: 0.25, y: 0.25),
            CGPoint(x: 0.75, y: 0.25),
            CGPoint(x: 0.75, y: 0.75),
            CGPoint(x: 0.25, y: 0.75),
        ])
        // Центр дигитайзера → центр области.
        let center = cal.apply(to: CGPoint(x: 0.5, y: 0.5))!
        XCTAssertEqual(center.x, 0.5, accuracy: 1e-6)
        XCTAssertEqual(center.y, 0.5, accuracy: 1e-6)

        // Левый край области (0.25, 0.5) дигитайзера → u=0.
        let left = cal.apply(to: CGPoint(x: 0.25, y: 0.5))!
        XCTAssertEqual(left.x, 0.0, accuracy: 1e-6)

        // За пределами — nil.
        XCTAssertNil(cal.apply(to: CGPoint(x: 0.05, y: 0.5)))
    }

    // MARK: Декодер

    func testHeuristicDecoderParsesReport() {
        let decoder = HeuristicHIDDecoder()
        // [id=0x08][flags=0x01][ph pl][xh xl][yh yl][tail]
        var bytes = Data([0x08, 0x01])
        append16(&bytes, 1023)   // pressure mid
        append16(&bytes, 16384)  // x
        append16(&bytes, 8192)   // y
        bytes.append(0x00)       // хвост (tilt и т.п.)

        let r = decoder.decode(bytes)!
        XCTAssertTrue(r.tipSwitch)
        XCTAssertFalse(r.eraser)
        XCTAssertEqual(r.x, Double(16384) / 32767.0, accuracy: 1e-9)
        XCTAssertEqual(r.y, Double(8192) / 32767.0, accuracy: 1e-9)
    }

    func testBridgeDecoder() {
        let decoder = BridgeReportDecoder()
        var bytes = Data([0x80, 0x03]) // tip + eraser
        append16(&bytes, 2047)
        append16(&bytes, 32767)
        append16(&bytes, 0)

        let r = decoder.decode(bytes)!
        XCTAssertTrue(r.tipSwitch)
        XCTAssertTrue(r.eraser)
        XCTAssertEqual(r.x, 1.0, accuracy: 1e-9)
        XCTAssertEqual(r.y, 0.0, accuracy: 1e-9)
    }

    private func append16(_ data: inout Data, _ value: UInt16) {
        data.append(UInt8(value >> 8))
        data.append(UInt8(value & 0xFF))
    }
}
