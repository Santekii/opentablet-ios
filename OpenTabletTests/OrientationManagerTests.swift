import XCTest
@testable import OpenTablet

/// Тесты расчёта поворота маппинга под ориентации.
final class OrientationManagerTests: XCTestCase {

    private func makeManager(mode: OrientationManager.Mode, offset: Int = 0) -> OrientationManager {
        let m = OrientationManager()
        m.mode = mode
        m.offsetSteps = offset
        return m
    }

    func testFollowDevicePortraitIsZero() {
        let m = makeManager(mode: .followDevice)
        // По умолчанию интерфейс — портрет.
        XCTAssertEqual(m.mappingRotationSteps, 0)
    }

    func testFixedPortraitIgnoresOffsetBase() {
        let m = makeManager(mode: .fixedPortrait, offset: 2)
        XCTAssertEqual(m.mappingRotationSteps, 2) // только ручной сдвиг
    }

    func testOffsetWrapsAround() {
        let m = makeManager(mode: .followDevice, offset: 5)
        // 5 mod 4 = 1
        XCTAssertEqual(m.mappingRotationSteps, 1)
    }

    func testDegreesMatchSteps() {
        for steps in 0...3 {
            let m = makeManager(mode: .fixedPortrait, offset: steps)
            XCTAssertEqual(m.mappingRotationDegrees, steps * 90)
        }
    }

    // MARK: UIDeviceOrientation helpers

    func testDeviceOrientationValidity() {
        XCTAssertTrue(UIDeviceOrientation.portrait.isValidInterfaceOrientation)
        XCTAssertTrue(UIDeviceOrientation.landscapeLeft.isValidInterfaceOrientation)
        XCTAssertFalse(UIDeviceOrientation.faceUp.isValidInterfaceOrientation)
        XCTAssertFalse(UIDeviceOrientation.unknown.isValidInterfaceOrientation)
    }

    func testInterfaceConversion() {
        XCTAssertEqual(UIDeviceOrientation.landscapeLeft.interfaceOrientation, .landscapeLeft)
        XCTAssertEqual(UIDeviceOrientation.portrait.interfaceOrientation, .portrait)
        XCTAssertEqual(UIDeviceOrientation.faceDown.interfaceOrientation, .portrait) // фолбэк
    }
}
