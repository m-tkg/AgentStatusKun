import CoreGraphics

public enum BarGeometry {
    /// バーのうち、残量ぶん（左から）塗る矩形。
    public static func filled(_ bar: CGRect, fraction: Double) -> CGRect {
        let f = CGFloat(min(max(fraction, 0), 1))
        return CGRect(x: bar.minX, y: bar.minY, width: bar.width * f, height: bar.height)
    }
}
