import AppKit
import Testing
@testable import Rimwave

struct NotchGeometryTests {
    @Test func measuresCameraGapInPoints() {
        let result = NotchGeometry.measure(
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            safeTop: 32, leftWidth: 666, rightWidth: 666
        )
        #expect(result == NotchGeometry(centerX: 756, topY: 982, width: 180, height: 32, hasNotch: true))
    }

    @Test func respectsDisplayOriginAndAsymmetricInsets() {
        let result = NotchGeometry.measure(
            frame: CGRect(x: -1728, y: -350, width: 1728, height: 1117),
            safeTop: 37, leftWidth: 770, rightWidth: 771
        )
        #expect(result == NotchGeometry(centerX: -864.5, topY: 767, width: 187, height: 37, hasNotch: true))
    }

    @Test func simulatesNotchOnExternalDisplay() {
        let result = NotchGeometry.measure(
            frame: CGRect(x: 1512, y: 120, width: 1920, height: 1080),
            safeTop: 0, leftWidth: nil, rightWidth: nil
        )
        #expect(result == NotchGeometry(centerX: 2472, topY: 1200, width: 176, height: 32, hasNotch: false))
    }

    @Test func preservesSafeHeightWhenAuxiliaryAreasAreUnavailableOrInvalid() {
        for left: CGFloat? in [nil, 0, 900] {
            let result = NotchGeometry.measure(
                frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                safeTop: 38, leftWidth: left, rightWidth: 666
            )
            #expect(result == NotchGeometry(centerX: 756, topY: 982, width: 176, height: 38, hasNotch: true))
        }
    }
}
