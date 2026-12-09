import UIKit

/// Colors follow the system light / dark setting automatically (dynamic UIColors).
enum XNTheme {
    private static func dyn(_ light: UInt32, _ dark: UInt32) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) }
    }
    static let clay = UIColor(hex: 0xD97757)
    static let clayText = dyn(0xBD5D3A, 0xE8916F)
    static let ink = dyn(0x29261B, 0xECE9E1)
    static let muted = dyn(0x8A857A, 0x9C978C)
    static let cream = dyn(0xFAF9F5, 0x2E2C28)
    static let line = dyn(0xE2DED5, 0x3B3934)
    // XiaoNing palette (Apple keyboard shapes, warm XiaoNing colours)
    static let kbBackground = dyn(0xECEAE4, 0x232220)
    static let key = dyn(0xFFFFFF, 0x46443F)
    static let keyDark = dyn(0xD5D2CA, 0x34322E)
    static let keyText = dyn(0x29261B, 0xECE9E1)
    static let keyPressed = dyn(0xC9C5BB, 0x5C5953)
    static let field = dyn(0xFFFFFF, 0x1E1D1B)
    static let online = UIColor(hex: 0x3BAA5C)

    static func font(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont {
        // PingFang for both Chinese and Latin so mixed text sits on one center line
        let name: String
        switch weight {
        case .semibold, .bold: name = "PingFangSC-Semibold"
        case .medium: name = "PingFangSC-Medium"
        default: name = "PingFangSC-Regular"
        }
        return UIFont(name: name, size: size) ?? .systemFont(ofSize: size, weight: weight)
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// The speech-bubble logo with 宁 drawn from strokes (same as the desktop icon).
final class LogoView: UIView {
    override init(frame: CGRect) { super.init(frame: frame); backgroundColor = .clear; isOpaque = false }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ rect: CGRect) {
        let s = min(bounds.width, bounds.height) / 100
        let bubble = UIBezierPath()
        bubble.move(to: CGPoint(x: 14 * s, y: 6 * s))
        bubble.addLine(to: CGPoint(x: 86 * s, y: 6 * s))
        bubble.addArc(withCenter: CGPoint(x: 86 * s, y: 18 * s), radius: 12 * s, startAngle: -.pi / 2, endAngle: 0, clockwise: true)
        bubble.addLine(to: CGPoint(x: 98 * s, y: 64 * s))
        bubble.addArc(withCenter: CGPoint(x: 86 * s, y: 64 * s), radius: 12 * s, startAngle: 0, endAngle: .pi / 2, clockwise: true)
        bubble.addLine(to: CGPoint(x: 40 * s, y: 76 * s))
        bubble.addLine(to: CGPoint(x: 16 * s, y: 96 * s))
        bubble.addLine(to: CGPoint(x: 22 * s, y: 76 * s))
        bubble.addLine(to: CGPoint(x: 14 * s, y: 76 * s))
        bubble.addArc(withCenter: CGPoint(x: 14 * s, y: 64 * s), radius: 12 * s, startAngle: .pi / 2, endAngle: .pi, clockwise: true)
        bubble.addLine(to: CGPoint(x: 2 * s, y: 18 * s))
        bubble.addArc(withCenter: CGPoint(x: 14 * s, y: 18 * s), radius: 12 * s, startAngle: .pi, endAngle: -.pi / 2, clockwise: true)
        XNTheme.clay.setFill(); bubble.fill()
        let stroke = UIBezierPath()
        let pts: [[(CGFloat, CGFloat)]] = [[(50, 15), (51, 22)], [(29, 36), (32, 28), (68, 28), (65, 36)], [(26, 45), (74, 45)], [(50, 45), (50, 67), (43, 63)]]
        for p in pts {
            stroke.move(to: CGPoint(x: p[0].0 * s, y: p[0].1 * s))
            for q in p.dropFirst() { stroke.addLine(to: CGPoint(x: q.0 * s, y: q.1 * s)) }
        }
        stroke.lineWidth = 7 * s; stroke.lineCapStyle = .round; stroke.lineJoinStyle = .round
        UIColor(hex: 0xFAF9F5).setStroke(); stroke.stroke()
    }
}
