import UIKit

/// The key area. Instead of each key being its own button (which drops a tap when two fingers overlap,
/// or when you hit the small gap between keys), this view takes every touch, picks the nearest key and
/// fires it. Rolling typing works: when a new finger lands, the previous key is committed at once.
final class TouchPad: UIView {
    var onPress: ((UIButton) -> Void)?       // finger down on a key (feedback)
    var onRelease: ((UIButton) -> Void)?     // finger up (restore look)
    var onFire: ((UIButton) -> Void)?        // the key's action

    private var active: [ObjectIdentifier: (touch: UITouch, key: UIButton, fired: Bool)] = [:]
    private var keysCache: [UIButton]?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func keysChanged() { keysCache = nil }

    /// scrollable areas (the pinyin syllable column) keep handling their own touches
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let v = super.hitTest(point, with: event) else { return nil }
        var p: UIView? = v
        while let x = p, x !== self {
            if x is UIScrollView { return v }
            p = x.superview
        }
        return self
    }

    private func keys() -> [UIButton] {
        if let k = keysCache { return k }
        var out: [UIButton] = []
        func walk(_ v: UIView) {
            if v is UIScrollView { return }
            if let b = v as? UIButton, !b.isHidden, b.alpha > 0.01 { out.append(b); return }
            v.subviews.forEach(walk)
        }
        walk(self)
        keysCache = out
        return out
    }

    private func nearest(_ p: CGPoint) -> UIButton? {
        var best: UIButton?, bestD = CGFloat.greatestFiniteMagnitude
        for k in keys() {
            let f = k.convert(k.bounds, to: self)
            if f.contains(p) { return k }
            let dx = max(f.minX - p.x, 0, p.x - f.maxX), dy = max(f.minY - p.y, 0, p.y - f.maxY)
            let d = dx * dx + dy * dy
            if d < bestD { bestD = d; best = k }
        }
        return bestD < 30 * 30 ? best : nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // rolling: commit whatever is still held before the new key goes down
        for (id, a) in active where !a.fired {
            onFire?(a.key)
            active[id] = (a.touch, a.key, true)
        }
        for t in touches {
            guard let k = nearest(t.location(in: self)) else { continue }
            active[ObjectIdentifier(t)] = (t, k, false)
            onPress?(k)
            if k.accessibilityIdentifier == "delete" {        // delete fires on touch down, then repeats
                onFire?(k)
                active[ObjectIdentifier(t)] = (t, k, true)
                startRepeat(k)
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            guard let a = active.removeValue(forKey: ObjectIdentifier(t)) else { continue }
            if !a.fired { onFire?(a.key) }
            onRelease?(a.key)
            if a.key.accessibilityIdentifier == "delete" { stopRepeat() }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            guard let a = active.removeValue(forKey: ObjectIdentifier(t)) else { continue }
            onRelease?(a.key)
            if a.key.accessibilityIdentifier == "delete" { stopRepeat() }
        }
    }

    // MARK: delete repeat (Apple-like: wait 0.45 s, then ~12 per second, faster after a while)
    private var repeatTimer: Timer?
    private var repeatCount = 0
    private func startRepeat(_ k: UIButton) {
        stopRepeat()
        repeatCount = 0
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            self?.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.repeatCount += 1
                self.onFire?(k)
                if self.repeatCount > 20 { self.onFire?(k) }     // speeds up when held long
            }
        }
    }
    private func stopRepeat() { repeatTimer?.invalidate(); repeatTimer = nil }
}

/// Full-width punctuation (，。、) sits at the bottom-left of its glyph box; draw it centred on the key.
enum GlyphImage {
    private static var cache: [String: UIImage] = [:]
    static func centered(_ text: String, size: CGFloat) -> UIImage {
        let key = "\(text)|\(size)"
        if let i = cache[key] { return i }
        let font = UIFont(name: "PingFangSC-Regular", size: size) ?? .systemFont(ofSize: size)
        let attr = NSAttributedString(string: text, attributes: [.font: font])
        let line = CTLineCreateWithAttributedString(attr)
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let side = max(ink.width, ink.height) + 2
        let r = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        let img = r.image { ctx in
            let c = ctx.cgContext
            c.translateBy(x: 0, y: side)
            c.scaleBy(x: 1, y: -1)
            c.textPosition = CGPoint(x: (side - ink.width) / 2 - ink.minX, y: (side - ink.height) / 2 - ink.minY)
            CTLineDraw(line, c)
        }.withRenderingMode(.alwaysTemplate)
        cache[key] = img
        return img
    }
}
