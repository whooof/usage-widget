import Foundation
import Testing
@testable import UsageWidgetKit

@Suite(.serialized)
struct BarColorTests {
    @Test
    func testZeroPercentIsPureGreen() {
        let (r, g, b) = BarColor.rgb(forPercent: 0)
        #expect(abs((r) - (0x3f / 255.0)) <= 0.001)
        #expect(abs((g) - (0xb9 / 255.0)) <= 0.001)
        #expect(abs((b) - (0x50 / 255.0)) <= 0.001)
    }

    @Test
    func testNinetyPercentAndAboveIsPureRed() {
        let (r90, g90, b90) = BarColor.rgb(forPercent: 90)
        let (r100, g100, b100) = BarColor.rgb(forPercent: 100)
        #expect(abs((r90) - (0xe5 / 255.0)) <= 0.001)
        #expect(abs((g90) - (0x48 / 255.0)) <= 0.001)
        #expect(abs((b90) - (0x4d / 255.0)) <= 0.001)
        #expect(r90 == r100)
        #expect(g90 == g100)
        #expect(b90 == b100)
    }

    @Test
    func testSeventyPercentIsPureYellow() {
        let (r, g, b) = BarColor.rgb(forPercent: 70)
        #expect(abs((r) - (0xf5 / 255.0)) <= 0.001)
        #expect(abs((g) - (0xa6 / 255.0)) <= 0.001)
        #expect(abs((b) - (0x23 / 255.0)) <= 0.001)
    }
}
