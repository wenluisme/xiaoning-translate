import AudioToolbox
import UIKit

/// 小宁键盘: XiaoNing action bar + English (26-key) / Chinese (9-key pinyin, offline dictionary).
/// Layout and colours follow the Apple keyboard.
final class KeyboardViewController: UIInputViewController {

    // MARK: state
    private enum Mode { case letters, numbers, symbols }
    private var chinese = UserDefaults.standard.object(forKey: "xn.chinese") as? Bool ?? true
    private var mode: Mode = .letters
    private var shift = false
    private var digits = ""                     // 9-key input still being composed
    private var fixed = ""                      // syllables picked from the left column
    private var candidates: [Lexicon.Candidate] = []
    private var undoText: String?
    private var busy = false
    private var composing: Bool { chinese && !digits.isEmpty }

    // MARK: metrics (Apple keyboard)
    private let rowH: CGFloat = 46
    private let gap: CGFloat = 8          // vertical gap between rows
    private let hgap: CGFloat = 6         // horizontal gap between keys
    private let barH: CGFloat = 44

    // MARK: views
    private let topArea = UIView()
    private let actionBar = UIView()
    private let candidateBar = UIScrollView()
    private let candidateStack = UIStackView()
    private let pinyinLabel = UILabel()
    private let body = TouchPad()
    private let haptic = UIImpactFeedbackGenerator(style: .light)
    private var settings = XNSettings.load()
    private var letterKeys: [UIButton] = []
    private weak var shiftKey: UIButton?
    private weak var punctKey: UIButton?
    private weak var resetKey: UIButton?
    private weak var returnKeyRef: UIButton?
    private let statusDot = UIView()
    private let undoButton = UIButton(type: .system)
    private var leftColumn: UIStackView?

    private let letterRows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    private let numberRows = ["1234567890", "-/:;()$&@\"", ".,?!'"]
    private let symbolRows = ["[]{}#%^*+=", "_\\|~<>€£¥•", ".,?!'"]
    private let zhNumberRows = ["1234567890", "-/：；（）¥@“”", "。，、？！."]
    private let zhSymbolRows = ["【】｛｝#%^*+=", "_—\\|～《》$&·", "…，^_^？！'"]

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = XNTheme.kbBackground
        // tell iOS our real height so the app moves its text field above the keyboard
        (inputView as UIInputView?)?.allowsSelfSizing = true
        let total = 6 + barH + 4 + rowH * 4 + gap * 3 + 4
        let h = view.heightAnchor.constraint(equalToConstant: total)
        h.priority = UILayoutPriority(999)
        h.isActive = true

        for v in [topArea, body] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        NSLayoutConstraint.activate([
            topArea.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            topArea.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            topArea.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            topArea.heightAnchor.constraint(equalToConstant: barH),
            body.topAnchor.constraint(equalTo: topArea.bottomAnchor, constant: 4),
            body.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            body.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            body.heightAnchor.constraint(equalToConstant: rowH * 4 + gap * 3),
        ])
        buildActionBar()
        buildCandidateBar()
        body.onPress = { [weak self] b in self?.keyDown(b) }
        body.onRelease = { [weak self] b in self?.keyUp(b) }
        body.onFire = { b in b.sendActions(for: .touchUpInside) }
        haptic.prepare()
        rebuildKeys()
        showTop()
        DispatchQueue.main.async { _ = Lexicon.shared.candidates(digits: "2") }  // load the dictionary before the first key
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        tryPairFromClipboard()
        if hasFullAccess { XNClient.shared.sharePairing() }
        applySettings()
        refreshStatus()
        #if DEBUG
        runTestScript()
        #endif
    }

    #if DEBUG
    /// Simulator testing: write lines to /tmp/xn-kbtest.txt, then open the keyboard.
    ///   xnpair:<code>   pair      xntest:<digits or letters>   type      xnwrite:<text>  type + 译成英文
    private func runTestScript() {
        let f = "/tmp/xn-kbtest.txt"
        guard let all = try? String(contentsOfFile: f, encoding: .utf8) else { return }
        try? FileManager.default.removeItem(atPath: f)
        var s = ""
        for line in all.split(separator: "\n").map(String.init) {
            if line.hasPrefix("xnpair:") { XNClient.shared.pair(fromCode: line); refreshStatus() }
            if line.hasPrefix("xnwrite:") {
                textDocumentProxy.insertText(String(line.dropFirst(8)))
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.tapEnglish() }
            }
            if line.hasPrefix("xnmode:en"), chinese { tapLang() }
            if line.hasPrefix("xntest:") { s = line }
        }
        guard !s.isEmpty else { return }
        let keys = Array(s.dropFirst(7))
        if keys.first?.isNumber == true, !chinese { tapLang() }
        for (i, k) in keys.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 + Double(i) * 0.12) { [weak self] in
                guard let self else { return }
                if k == "_" { self.pickCandidate(0) } else if k.isNumber { self.typeDigit(String(k)) } else { self.insertLetter(String(k)) }
            }
        }
    }
    #endif

    // MARK: - top bar

    private func buildActionBar() {
        pin(actionBar, in: topArea)
        let logo = LogoView()
        logo.translatesAutoresizingMaskIntoConstraints = false
        actionBar.addSubview(logo)
        let row = UIStackView()
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        actionBar.addSubview(row)
        for (title, sel, strong) in [("翻译", #selector(tapRead), false), ("译成英文", #selector(tapEnglish), true),
                                     ("其他语言", #selector(tapLanguages), false), ("润色", #selector(tapPolish), false)] {
            let b = chip(title, strong: strong)
            b.addTarget(self, action: sel, for: .touchUpInside)
            row.addArrangedSubview(b)
        }
        statusDot.backgroundColor = XNTheme.muted
        statusDot.layer.cornerRadius = 3.5
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        actionBar.addSubview(statusDot)
        undoButton.setTitle("撤销", for: .normal)
        undoButton.titleLabel?.font = XNTheme.font(13, .medium)
        undoButton.setTitleColor(XNTheme.clayText, for: .normal)
        undoButton.isHidden = true
        undoButton.addTarget(self, action: #selector(tapUndo), for: .touchUpInside)
        undoButton.translatesAutoresizingMaskIntoConstraints = false
        actionBar.addSubview(undoButton)
        NSLayoutConstraint.activate([
            logo.leadingAnchor.constraint(equalTo: actionBar.leadingAnchor, constant: 4),
            logo.centerYAnchor.constraint(equalTo: actionBar.centerYAnchor),
            logo.widthAnchor.constraint(equalToConstant: 26), logo.heightAnchor.constraint(equalToConstant: 26),
            row.centerXAnchor.constraint(equalTo: actionBar.centerXAnchor),
            row.centerYAnchor.constraint(equalTo: actionBar.centerYAnchor),
            statusDot.trailingAnchor.constraint(equalTo: actionBar.trailingAnchor, constant: -8),
            statusDot.centerYAnchor.constraint(equalTo: actionBar.centerYAnchor),
            statusDot.widthAnchor.constraint(equalToConstant: 7), statusDot.heightAnchor.constraint(equalToConstant: 7),
            undoButton.trailingAnchor.constraint(equalTo: statusDot.leadingAnchor, constant: -4),
            undoButton.centerYAnchor.constraint(equalTo: actionBar.centerYAnchor),
        ])
    }

    private func buildCandidateBar() {
        pin(candidateBar, in: topArea)
        candidateBar.showsHorizontalScrollIndicator = false
        pinyinLabel.font = XNTheme.font(12)
        pinyinLabel.textColor = XNTheme.muted
        pinyinLabel.translatesAutoresizingMaskIntoConstraints = false
        topArea.addSubview(pinyinLabel)
        candidateStack.spacing = 22
        candidateStack.alignment = .center
        candidateStack.translatesAutoresizingMaskIntoConstraints = false
        candidateBar.addSubview(candidateStack)
        NSLayoutConstraint.activate([
            pinyinLabel.leadingAnchor.constraint(equalTo: topArea.leadingAnchor, constant: 10),
            pinyinLabel.topAnchor.constraint(equalTo: topArea.topAnchor, constant: -3),
            candidateStack.leadingAnchor.constraint(equalTo: candidateBar.contentLayoutGuide.leadingAnchor, constant: 10),
            candidateStack.trailingAnchor.constraint(equalTo: candidateBar.contentLayoutGuide.trailingAnchor, constant: -10),
            candidateStack.topAnchor.constraint(equalTo: candidateBar.contentLayoutGuide.topAnchor, constant: 8),
            candidateStack.heightAnchor.constraint(equalTo: candidateBar.heightAnchor, constant: -8),
        ])
    }

    private func showTop() {
        actionBar.isHidden = composing
        candidateBar.isHidden = !composing
        pinyinLabel.isHidden = !composing
        guard composing else { return }
        pinyinLabel.text = previewText()
        candidateStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, c) in candidates.prefix(24).enumerated() {
            let b = UIButton(type: .custom)
            b.setTitle(c.word, for: .normal)
            b.titleLabel?.font = XNTheme.font(20, i == 0 ? .medium : .regular)
            b.setTitleColor(i == 0 ? XNTheme.clayText : XNTheme.keyText, for: .normal)
            b.tag = i
            b.addTarget(self, action: #selector(tapCandidate(_:)), for: .touchUpInside)
            candidateStack.addArrangedSubview(b)
        }
        candidateBar.setContentOffset(.zero, animated: false)
    }

    // MARK: - keys

    private func rebuildKeys() {
        body.subviews.forEach { $0.removeFromSuperview() }
        leftColumn = nil
        letterKeys = []
        if chinese && mode == .letters { buildT9() } else { buildQwerty() }
        body.keysChanged()
    }

    /// switch between "typing pinyin" and "idle" without rebuilding the keyboard
    private func refreshComposingKeys() {
        if let p = punctKey { p.setTitle(composing ? "分词" : "，。?!", for: .normal) }
        if let r = resetKey { setPunctOrTitle(r, composing ? "重输" : "、", size: composing ? 16 : 20, dark: composing) }
        if let r = returnKeyRef { r.setTitle(composing ? "确定" : "换行", for: .normal) }
        fillLeftColumn()
        body.keysChanged()
    }

    private func setPunctOrTitle(_ b: UIButton, _ t: String, size: CGFloat, dark: Bool) {
        b.backgroundColor = dark ? XNTheme.keyDark : XNTheme.key
        b.tag = dark ? 2 : 0
        b.accessibilityValue = t
        if ["，", "。", "、"].contains(t) {
            b.setTitle(nil, for: .normal)
            b.setImage(GlyphImage.centered(t, size: size), for: .normal)
            b.tintColor = XNTheme.keyText
        } else {
            b.setImage(nil, for: .normal)
            b.setTitle(t, for: .normal)
            b.setTitleColor(XNTheme.keyText, for: .normal)
            b.titleLabel?.font = XNTheme.font(size)
        }
    }

    private func refreshShift() {
        for k in letterKeys {
            if let t = k.title(for: .normal) { k.setTitle(shift ? t.uppercased() : t.lowercased(), for: .normal) }
        }
        shiftKey?.setImage(UIImage(systemName: shift ? "shift.fill" : "shift",
                                   withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .regular)), for: .normal)
    }

    /// rows of equal height; everything sized like the Apple keyboard
    private func buildQwerty() {
        let rows: [String]
        switch mode {
        case .letters: rows = letterRows
        case .numbers: rows = chinese ? zhNumberRows : numberRows
        case .symbols: rows = chinese ? zhSymbolRows : symbolRows
        }
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = gap
        stack.distribution = .fillEqually
        pin(stack, in: body)
        for (i, r) in rows.enumerated() {
            let row = UIStackView()
            row.spacing = hgap
            var keys: [UIButton] = []
            if i == 2 {
                let left: UIButton
                if mode == .letters {
                    left = iconKey(shift ? "shift.fill" : "shift")
                    left.addTarget(self, action: #selector(tapShift), for: .touchUpInside)
                    shiftKey = left
                } else {
                    left = key(mode == .numbers ? "#+=" : "123", size: 16, dark: true)
                    left.addTarget(self, action: #selector(tapSymbols), for: .touchUpInside)
                }
                keys.append(left)
            }
            var chars: [UIButton] = []
            for ch in r {
                let t = mode == .letters && shift ? String(ch).uppercased() : String(ch)
                let b = key(t, size: mode == .letters ? 23 : 21)
                b.addTarget(self, action: #selector(tapChar(_:)), for: .touchUpInside)
                chars.append(b)
                if mode == .letters { letterKeys.append(b) }
            }
            keys += chars
            if i == 2 { keys.append(deleteKey()) }
            keys.forEach { row.addArrangedSubview($0) }
            // all character keys share one width (a tenth of the row); side keys fill what's left equally
            let unit = (UIScreen.main.bounds.width - 8 - hgap * 9) / 10
            chars.forEach { $0.widthAnchor.constraint(equalToConstant: unit).isActive = true }
            if i == 2, let l = keys.first, let rgt = keys.last { l.widthAnchor.constraint(equalTo: rgt.widthAnchor).isActive = true }
            let wrap = UIView()
            row.translatesAutoresizingMaskIntoConstraints = false
            wrap.addSubview(row)
            NSLayoutConstraint.activate([
                row.topAnchor.constraint(equalTo: wrap.topAnchor), row.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
                row.centerXAnchor.constraint(equalTo: wrap.centerXAnchor),
                row.widthAnchor.constraint(lessThanOrEqualTo: wrap.widthAnchor),
            ])
            if i == 2 { row.widthAnchor.constraint(equalTo: wrap.widthAnchor).isActive = true }
            stack.addArrangedSubview(wrap)
        }
        // bottom row: [123][中/EN] [ space ] [return]  (Apple proportions)
        let row = UIStackView()
        row.spacing = hgap
        let m = key(mode == .letters ? "123" : (chinese ? "拼音" : "ABC"), size: 16, dark: true)
        m.addTarget(self, action: #selector(tapMode), for: .touchUpInside)
        let lang = langKey()
        lang.addTarget(self, action: #selector(tapLang), for: .touchUpInside)
        let space = key(chinese ? "空格" : "space", size: 16)
        space.addTarget(self, action: #selector(tapSpace), for: .touchUpInside)
        let ret = returnKey()
        [m, lang, space, ret].forEach { row.addArrangedSubview($0) }
        let W = UIScreen.main.bounds.width - 8
        m.widthAnchor.constraint(equalToConstant: W * 0.125).isActive = true
        lang.widthAnchor.constraint(equalToConstant: W * 0.125).isActive = true
        ret.widthAnchor.constraint(equalToConstant: W * 0.24).isActive = true
        stack.addArrangedSubview(row)
    }

    /// Apple-style 9-key:
    ///   [123 ] [，。?!] [ABC] [DEF ] [ ⌫ ]
    ///   [#@¥ ] [GHI ] [JKL] [MNO ] [ 。 ]
    ///   [ABC ] [PQRS] [TUV] [WXYZ] [    ]
    ///   [ ， ] [重输 ] [  空格   ] [ ⏎  ]
    /// While typing, the left column (rows 1-3) lists pinyin syllables.
    private func buildT9() {
        let W = UIScreen.main.bounds.width - 8
        let colW = (W - hgap * 4) / 5
        let outer = UIStackView()
        outer.spacing = hgap
        outer.alignment = .fill
        pin(outer, in: body)

        // left column
        let left = UIStackView()
        left.axis = .vertical
        left.spacing = gap
        let upper = UIView()
        upper.heightAnchor.constraint(equalToConstant: rowH * 3 + gap * 2).isActive = true
        left.addArrangedSubview(upper)
        let comma = key("，", size: 20)
        comma.addTarget(self, action: #selector(tapPunct(_:)), for: .touchUpInside)
        left.addArrangedSubview(comma)
        left.widthAnchor.constraint(equalToConstant: colW).isActive = true
        leftUpper = upper
        fillLeftColumn()

        // centre: 3×3 + bottom
        let center = UIStackView()
        center.axis = .vertical
        center.spacing = gap
        center.distribution = .fillEqually
        let labels = [["，。?!", "ABC", "DEF"], ["GHI", "JKL", "MNO"], ["PQRS", "TUV", "WXYZ"]]
        let codes = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]]
        for r in 0..<3 {
            let row = UIStackView(); row.spacing = hgap; row.distribution = .fillEqually
            for c in 0..<3 {
                let isPunct = r == 0 && c == 0
                let b = key(isPunct && composing ? "分词" : labels[r][c], size: isPunct ? 16 : 17, spaced: !isPunct)
                b.accessibilityIdentifier = codes[r][c]
                b.addTarget(self, action: #selector(tapT9(_:)), for: .touchUpInside)
                if isPunct { punctKey = b }
                row.addArrangedSubview(b)
            }
            center.addArrangedSubview(row)
        }
        let bottom = UIStackView(); bottom.spacing = hgap
        let reset = key("", size: 16)
        setPunctOrTitle(reset, composing ? "重输" : "、", size: composing ? 16 : 20, dark: composing)
        reset.addTarget(self, action: #selector(tapResetOrPunct(_:)), for: .touchUpInside)
        resetKey = reset
        let space = key("空格", size: 16)
        space.addTarget(self, action: #selector(tapSpace), for: .touchUpInside)
        bottom.addArrangedSubview(reset)
        bottom.addArrangedSubview(space)
        reset.widthAnchor.constraint(equalToConstant: colW).isActive = true
        center.addArrangedSubview(bottom)

        // right column: ⌫, 。, tall return
        let right = UIStackView()
        right.axis = .vertical
        right.spacing = gap
        let dot = key("。", size: 20)
        dot.addTarget(self, action: #selector(tapPunct(_:)), for: .touchUpInside)
        let ret = returnKey()
        let del = deleteKey()
        [del, dot, ret].forEach { right.addArrangedSubview($0) }
        del.heightAnchor.constraint(equalToConstant: rowH).isActive = true
        dot.heightAnchor.constraint(equalToConstant: rowH).isActive = true
        right.widthAnchor.constraint(equalToConstant: colW).isActive = true

        [left, center, right].forEach { outer.addArrangedSubview($0) }
    }

    private weak var leftUpper: UIView?

    private func fillLeftColumn() {
        guard let upper = leftUpper else { return }
        upper.subviews.forEach { $0.removeFromSuperview() }
        if composing {
            let scroll = UIScrollView()
            scroll.showsVerticalScrollIndicator = false
            scroll.backgroundColor = XNTheme.keyDark
            scroll.layer.cornerRadius = 8
            pin(scroll, in: upper)
            let col = UIStackView()
            col.axis = .vertical
            col.translatesAutoresizingMaskIntoConstraints = false
            scroll.addSubview(col)
            NSLayoutConstraint.activate([
                col.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 2),
                col.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -2),
                col.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor),
                col.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor),
            ])
            let rest = String(digits.dropFirst(Lexicon.digits(fixed).count))
            for s in rest.isEmpty ? [] : Lexicon.shared.syllables(forDigits: rest) {
                let b = UIButton(type: .custom)
                b.setTitle(s, for: .normal)
                b.titleLabel?.font = XNTheme.font(16)
                b.setTitleColor(XNTheme.keyText, for: .normal)
                b.heightAnchor.constraint(equalToConstant: 36).isActive = true
                b.addTarget(self, action: #selector(tapSyllable(_:)), for: .touchUpInside)
                col.addArrangedSubview(b)
            }
            leftColumn = col
        } else {
            let col = UIStackView()
            col.axis = .vertical
            col.spacing = gap
            col.distribution = .fillEqually
            pin(col, in: upper)
            let n = key("123", size: 16, dark: true); n.addTarget(self, action: #selector(tapMode), for: .touchUpInside)
            let s = key("#@¥", size: 16, dark: true); s.addTarget(self, action: #selector(tapZhSymbols), for: .touchUpInside)
            let e = key("ABC", size: 16, dark: true); e.addTarget(self, action: #selector(tapLang), for: .touchUpInside)
            [n, s, e].forEach { col.addArrangedSubview($0) }
            leftColumn = nil
        }
    }

    private func returnKey() -> UIButton {
        let ret = key(composing ? "确定" : "换行", size: 16)
        ret.titleLabel?.font = XNTheme.font(16, .medium)
        ret.backgroundColor = XNTheme.clay
        ret.tag = 3
        ret.setTitleColor(.white, for: .normal)
        ret.accessibilityIdentifier = "return"
        returnKeyRef = ret
        ret.addTarget(self, action: #selector(tapReturn), for: .touchUpInside)
        return ret
    }

    private func deleteKey() -> UIButton {
        let del = iconKey("delete.left")
        del.addTarget(self, action: #selector(tapDelete), for: .touchUpInside)
        del.accessibilityIdentifier = "delete"      // TouchPad fires it on touch down and repeats while held
        return del
    }

    private func key(_ title: String, size: CGFloat = 22, spaced: Bool = false, dark: Bool = false) -> UIButton {
        let b = UIButton(type: .custom)
        if spaced {   // "A B C" like the Apple 9-key
            let a = NSAttributedString(string: title, attributes: [.kern: 2.0, .font: UIFont.systemFont(ofSize: size, weight: .regular), .foregroundColor: XNTheme.keyText])
            b.setAttributedTitle(a, for: .normal)
        } else {
            b.setTitle(title, for: .normal)
            b.setTitleColor(XNTheme.keyText, for: .normal)
            b.titleLabel?.font = title.unicodeScalars.allSatisfy({ $0.isASCII })
                ? UIFont.systemFont(ofSize: size, weight: .regular) : XNTheme.font(size)
        }
        b.contentVerticalAlignment = .center
        b.contentHorizontalAlignment = .center
        b.backgroundColor = dark ? XNTheme.keyDark : XNTheme.key
        b.layer.cornerRadius = 8
        b.tag = dark ? 2 : 0
        b.layer.shadowColor = UIColor.black.cgColor
        b.layer.shadowOpacity = 0.18
        b.layer.shadowOffset = CGSize(width: 0, height: 1)
        b.layer.shadowRadius = 0
        b.isUserInteractionEnabled = false          // touches are handled by TouchPad
        if ["，", "。", "、"].contains(title) { setPunctOrTitle(b, title, size: size, dark: dark) }
        return b
    }

    private func iconKey(_ symbol: String) -> UIButton {
        let b = key("", dark: true)
        b.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .regular)), for: .normal)
        b.tintColor = XNTheme.keyText
        return b
    }

    private func langKey() -> UIButton {
        let b = key("", dark: true)
        let t = NSMutableAttributedString()
        let p = NSMutableParagraphStyle(); p.alignment = .center
        t.append(NSAttributedString(string: chinese ? "英" : "中", attributes: [.font: XNTheme.font(17), .foregroundColor: XNTheme.keyText, .paragraphStyle: p]))
        b.setAttributedTitle(t, for: .normal)
        return b
    }

    private func chip(_ title: String, strong: Bool) -> UIButton {
        let b = UIButton(type: .custom)
        b.setTitle(title, for: .normal)
        b.titleLabel?.font = XNTheme.font(14, strong ? .medium : .regular)
        b.setTitleColor(strong ? .white : (title == "翻译" ? XNTheme.clayText : XNTheme.ink), for: .normal)
        if title == "翻译" { b.titleLabel?.font = XNTheme.font(14, .semibold) }
        b.backgroundColor = strong ? XNTheme.clay : XNTheme.cream
        b.layer.cornerRadius = 8
        b.layer.borderWidth = strong ? 0 : 1
        b.layer.borderColor = XNTheme.line.resolvedColor(with: traitCollection).cgColor
        b.contentEdgeInsets = UIEdgeInsets(top: 0, left: 11, bottom: 0, right: 11)
        b.heightAnchor.constraint(equalToConstant: 32).isActive = true
        return b
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        func refresh(_ v: UIView) {   // CGColors don't follow light/dark by themselves
            if let b = v as? UIButton, b.layer.borderWidth > 0 { b.layer.borderColor = XNTheme.line.resolvedColor(with: traitCollection).cgColor }
            v.subviews.forEach(refresh)
        }
        refresh(view)
    }

    private func keyDown(_ b: UIButton) {
        if b.tag != 3 { b.backgroundColor = XNTheme.keyPressed }
        if settings.haptic && hasFullAccess { haptic.impactOccurred(intensity: 0.7); haptic.prepare() }
        if settings.sound { AudioServicesPlaySystemSound(1104) }   // the standard key click
    }

    /// settings changed in the 小宁键盘 app
    private func applySettings() {
        apply(XNSettings.load())
        Task { [weak self] in
            let s = await XNSettings.fetch()
            await MainActor.run { self?.apply(s) }
        }
    }

    private func apply(_ new: XNSettings) {
        settings = new
        let d = UserDefaults.standard
        if settings.historyResetAt > d.double(forKey: "xn.historyClearedAt") {
            history = [:]
            d.removeObject(forKey: "xn.picks")
            d.set(settings.historyResetAt, forKey: "xn.historyClearedAt")
        }
        // 「默认输入」 changed in the app → switch once (switching with 中/英 later still works)
        if d.object(forKey: "xn.appliedStart") as? Bool != settings.startChinese {
            d.set(settings.startChinese, forKey: "xn.appliedStart")
            if chinese != settings.startChinese { chinese = settings.startChinese; mode = .letters; rebuildKeys(); showTop() }
            d.set(chinese, forKey: "xn.chinese")
        }
    }

    private func keyUp(_ b: UIButton) {
        let base: UIColor = b.tag == 3 ? XNTheme.clay : (b.tag == 2 ? XNTheme.keyDark : XNTheme.key)
        UIView.animate(withDuration: 0.12) { b.backgroundColor = base }
    }

    // MARK: - typing (English / symbols)

    @objc private func tapChar(_ b: UIButton) {
        guard let t = b.title(for: .normal) else { return }
        insertLetter(t)
    }

    private func insertLetter(_ t: String) {
        commitComposing()
        textDocumentProxy.insertText(t)
        if shift && mode == .letters { shift = false; refreshShift() }
        hideUndo()
    }

    @objc private func tapShift() { shift.toggle(); refreshShift() }
    @objc private func tapSymbols() { mode = mode == .numbers ? .symbols : .numbers; rebuildKeys() }
    @objc private func tapZhSymbols() { commitComposing(); mode = .symbols; rebuildKeys() }
    @objc private func tapMode() { commitComposing(); mode = mode == .letters ? .numbers : .letters; rebuildKeys() }

    @objc private func tapLang() {
        commitComposing(raw: true)
        chinese.toggle()
        UserDefaults.standard.set(chinese, forKey: "xn.chinese")
        shift = false
        mode = .letters
        rebuildKeys()
        showTop()
    }

    @objc private func tapSpace() {
        if composing { pickCandidate(0); return }
        textDocumentProxy.insertText(" ")
    }

    @objc private func tapReturn() {
        if composing { commitComposing(raw: true); return }
        textDocumentProxy.insertText("\n")
    }

    @objc private func tapResetOrPunct(_ b: UIButton) {
        if composing { tapReset() } else { tapPunct(b) }
    }

    @objc private func tapPunct(_ b: UIButton) {
        guard let t = b.accessibilityValue ?? b.title(for: .normal) else { return }
        commitComposing()
        textDocumentProxy.insertText(t)
    }

    @objc private func tapDelete() {
        if composing {
            digits.removeLast()
            if !fixed.isEmpty && Lexicon.digits(fixed).count > digits.count { fixed = "" }
            updateComposition()
            return
        }
        textDocumentProxy.deleteBackward()
    }

    private var deleteTimer: Timer?
    @objc private func holdDelete(_ g: UILongPressGestureRecognizer) {
        switch g.state {
        case .began: deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in self?.tapDelete() }
        case .ended, .cancelled, .failed: deleteTimer?.invalidate(); deleteTimer = nil
        default: break
        }
    }

    // MARK: - 9-key Chinese

    @objc private func tapT9(_ b: UIButton) {
        guard let d = b.accessibilityIdentifier else { return }
        if d == "1" {
            if composing { pickCandidate(0) } else { showPunctuation() }
            return
        }
        typeDigit(d)
    }

    private func typeDigit(_ d: String) {
        hideUndo()
        digits += d
        updateComposition()
    }

    /// 「，。?!」 key when not typing: the Chinese punctuation list in the candidate bar
    private func showPunctuation() {
        commitComposing()
        textDocumentProxy.insertText("，")
    }

    @objc private func tapReset() {
        guard composing else { return }
        digits = ""; fixed = ""
        updateComposition()
    }

    @objc private func tapSyllable(_ b: UIButton) {
        guard let s = b.title(for: .normal) else { return }
        fixed += s
        updateComposition()
    }

    @objc private func tapCandidate(_ b: UIButton) { pickCandidate(b.tag) }

    private func updateComposition() {
        #if DEBUG
        let t0 = CACurrentMediaTime()
        defer {
            let ms = (CACurrentMediaTime() - t0) * 1000
            let line = String(format: "%@ %.1fms %@\n", digits, ms, candidates.prefix(3).map(\.word).joined(separator: ","))
            if let h = FileHandle(forWritingAtPath: "/tmp/xn-kbtiming.txt") { h.seekToEndOfFile(); h.write(Data(line.utf8)); h.closeFile() }
            else { try? line.write(toFile: "/tmp/xn-kbtiming.txt", atomically: false, encoding: .utf8) }
        }
        #endif
        let before = leftColumn != nil
        candidates = digits.isEmpty ? [] : rankByHistory(Lexicon.shared.candidates(digits: digits, fixed: fixed))
        showTop()
        if before != composing { refreshComposingKeys() } else if composing { fillLeftColumn() }
    }

    /// pinyin of the best match, shown above the candidates (nothing is put in the text field until you pick)
    private func previewText() -> String {
        guard let best = candidates.first else { return fixed + String(digits.dropFirst(Lexicon.digits(fixed).count)) }
        if best.consumed >= digits.count { return best.pinyin }
        let rest = String(digits.dropFirst(best.consumed))
        return best.pinyin + "'" + (Lexicon.shared.candidates(digits: rest).first?.pinyin ?? rest)
    }

    // words you pick often move to the front (only among candidates for the same keys)
    private lazy var history: [String: Int] = UserDefaults.standard.dictionary(forKey: "xn.picks") as? [String: Int] ?? [:]
    private func remember(_ w: String) {
        history[w, default: 0] += 1
        if history.count > 3000 { history = history.filter { $0.value > 1 } }
        UserDefaults.standard.set(history, forKey: "xn.picks")
    }
    private func rankByHistory(_ c: [Lexicon.Candidate]) -> [Lexicon.Candidate] {
        guard !history.isEmpty else { return c }
        let full = c.filter { $0.consumed == digits.count }
        let boosted = full.filter { (history[$0.word] ?? 0) > 0 }.sorted { (history[$0.word] ?? 0) > (history[$1.word] ?? 0) }
        return boosted + c.filter { !boosted.contains($0) }
    }

    private func pickCandidate(_ i: Int) {
        guard i < candidates.count else { commitComposing(raw: true); return }
        let c = candidates[i]
        remember(c.word)
        textDocumentProxy.insertText(c.word)          // straight into the text field
        digits = String(digits.dropFirst(c.consumed))
        fixed = ""
        updateComposition()
    }

    /// Ends Chinese input. raw: type the pinyin letters as they are.
    private func commitComposing(raw: Bool = false) {
        guard composing else { return }
        if raw {
            textDocumentProxy.insertText(previewText().replacingOccurrences(of: "'", with: ""))
        } else if let c = candidates.first, c.consumed >= digits.count {
            textDocumentProxy.insertText(c.word)
        }
        digits = ""; fixed = ""; candidates = []
        showTop()
        refreshComposingKeys()
    }

    // MARK: - XiaoNing actions

    private var fullText: String {
        (textDocumentProxy.documentContextBeforeInput ?? "") + (textDocumentProxy.selectedText ?? "") + (textDocumentProxy.documentContextAfterInput ?? "")
    }

    @objc private func tapRead() {
        commitComposing()
        var text = textDocumentProxy.selectedText ?? ""
        if text.isEmpty, hasFullAccess { text = UIPasteboard.general.string ?? "" }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return toast(hasFullAccess ? "先复制客户的消息，再点「翻译」" : "请在设置里给小宁键盘打开「允许完全访问」")
        }
        let card = TranslateCardView()
        card.onClose = { [weak self] in self?.closeOverlay() }
        card.onFill = { [weak self] reply in
            self?.textDocumentProxy.insertText(reply)
            self?.closeOverlay()
        }
        card.onCopy = { [weak self] reply in UIPasteboard.general.string = reply; self?.toast("已复制") }
        showOverlay(card)
        Task {
            do {
                let raw = try await XNClient.shared.run(action: "read", text: text) { partial in card.update(raw: partial, done: false) }
                await MainActor.run { card.update(raw: raw, done: true) }
            } catch {
                await MainActor.run { card.fail(error.localizedDescription) }
            }
        }
    }

    @objc private func tapEnglish() { rewrite(lang: "English") }
    @objc private func tapPolish() { rewrite(lang: nil) }

    @objc private func tapLanguages() {
        commitComposing()
        let picker = LanguagePickerView()
        picker.onPick = { [weak self] lang in self?.closeOverlay(); self?.rewrite(lang: lang) }
        picker.onClose = { [weak self] in self?.closeOverlay() }
        showOverlay(picker)
    }

    private func rewrite(lang: String?) {
        commitComposing()
        guard !busy else { return }
        let selected = textDocumentProxy.selectedText ?? ""
        let text = selected.isEmpty ? fullText : selected
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return toast("先在输入框里写好要发的内容") }
        busy = true
        toast(lang == nil ? "润色中…" : "翻译中…", sticky: true)
        Task {
            defer { busy = false }
            do {
                let out = try await XNClient.shared.run(action: "write", text: text, lang: lang) { _ in }
                await MainActor.run {
                    self.replace(original: text, selectionOnly: !selected.isEmpty, with: out.trimmingCharacters(in: .whitespacesAndNewlines))
                    self.hideToast()
                }
            } catch {
                await MainActor.run { self.toast(error.localizedDescription) }
            }
        }
    }

    private func replace(original: String, selectionOnly: Bool, with new: String) {
        if selectionOnly {
            textDocumentProxy.insertText(new)
        } else {
            let after = textDocumentProxy.documentContextAfterInput ?? ""
            textDocumentProxy.adjustTextPosition(byCharacterOffset: after.count)
            for _ in 0..<original.count { textDocumentProxy.deleteBackward() }
            textDocumentProxy.insertText(new)
        }
        undoText = original
        undoReplacement = new
        undoButton.isHidden = false
    }

    private var undoReplacement = ""
    @objc private func tapUndo() {
        guard let old = undoText else { return }
        for _ in 0..<undoReplacement.count { textDocumentProxy.deleteBackward() }
        textDocumentProxy.insertText(old)
        hideUndo()
    }
    private func hideUndo() { undoText = nil; undoButton.isHidden = true }

    // MARK: - overlays, toast, status

    private var overlay: UIView?
    private func showOverlay(_ v: UIView) {
        overlay?.removeFromSuperview()
        body.isHidden = true
        topArea.isHidden = true
        overlay = v
        v.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 6),
            v.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6),
            v.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            v.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6),
        ])
    }
    private func closeOverlay() {
        overlay?.removeFromSuperview(); overlay = nil
        body.isHidden = false; topArea.isHidden = false
    }

    private let toastLabel = UILabel()
    private func toast(_ s: String, sticky: Bool = false) {
        if toastLabel.superview == nil {
            toastLabel.font = XNTheme.font(13)
            toastLabel.textColor = .white
            toastLabel.textAlignment = .center
            toastLabel.numberOfLines = 2
            toastLabel.backgroundColor = UIColor.black.withAlphaComponent(0.75)
            toastLabel.layer.cornerRadius = 10
            toastLabel.clipsToBounds = true
            toastLabel.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(toastLabel)
            NSLayoutConstraint.activate([
                toastLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                toastLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                toastLabel.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -40),
                toastLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 38),
            ])
        }
        toastLabel.text = "   \(s)   "
        toastLabel.isHidden = false
        view.bringSubviewToFront(toastLabel)
        if !sticky {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
                if self?.toastLabel.text == "   \(s)   " { self?.hideToast() }
            }
        }
    }
    private func hideToast() { toastLabel.isHidden = true }

    private func refreshStatus() {
        statusDot.backgroundColor = XNTheme.muted
        Task {
            let ok = await XNClient.shared.ping()
            await MainActor.run { self.statusDot.backgroundColor = ok ? XNTheme.online : XNTheme.muted }
        }
    }

    private func tryPairFromClipboard() {
        guard hasFullAccess, UIPasteboard.general.hasStrings,
              let s = UIPasteboard.general.string, s.hasPrefix("xnpair:") else { return }
        if XNClient.shared.pair(fromCode: s) {
            UIPasteboard.general.string = ""
            toast("已连接你的电脑")
        }
    }

    private func pin(_ v: UIView, in parent: UIView, insets: UIEdgeInsets = .zero) {
        v.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: insets.left),
            v.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -insets.right),
            v.topAnchor.constraint(equalTo: parent.topAnchor, constant: insets.top),
            v.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -insets.bottom),
        ])
    }
}
