import Foundation

/// Smooth gradient green (0%) → yellow (70%) → red (90%+), ported from
/// the Python widget's `theme.bar_color()`.
public enum BarColor {
    private static let green = (r: 0x3f, g: 0xb9, b: 0x50)
    private static let yellow = (r: 0xf5, g: 0xa6, b: 0x23)
    private static let red = (r: 0xe5, g: 0x48, b: 0x4d)

    public static func rgb(forPercent percent: Double) -> (r: Double, g: Double, b: Double) {
        if percent >= 90 {
            return normalized(red)
        }
        if percent >= 70 {
            let t = (percent - 70) / 20
            return normalized(lerp(yellow, red, t))
        }
        let t = max(0.0, percent) / 70
        return normalized(lerp(green, yellow, t))
    }

    private static func lerp(_ a: (r: Int, g: Int, b: Int), _ b: (r: Int, g: Int, b: Int), _ t: Double) -> (r: Double, g: Double, b: Double) {
        (
            Double(a.r) + (Double(b.r) - Double(a.r)) * t,
            Double(a.g) + (Double(b.g) - Double(a.g)) * t,
            Double(a.b) + (Double(b.b) - Double(a.b)) * t
        )
    }

    private static func normalized(_ c: (r: Int, g: Int, b: Int)) -> (r: Double, g: Double, b: Double) {
        (Double(c.r) / 255, Double(c.g) / 255, Double(c.b) / 255)
    }

    private static func normalized(_ c: (r: Double, g: Double, b: Double)) -> (r: Double, g: Double, b: Double) {
        (c.r / 255, c.g / 255, c.b / 255)
    }
}
