import UIKit

/// The translate card shown in place of the keys: 译文 / 对方想表达 / 建议回复, all centered.
final class TranslateCardView: UIView {
    var onClose: (() -> Void)?
    var onFill: ((String) -> Void)?
    var onCopy: ((String) -> Void)?

    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private let card = UIView()
    private let title = UILabel()
    private let transLabel = UILabel()
    private let meaningLabel = UILabel()
    private let replyLabel = UILabel()
    private let noteLabel = UILabel()
    private let fillButton = UIButton(type: .custom)
    private let copyButton = UIButton(type: .custom)
    private var result = ReadResult("")
    private var showingChinese = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = XNTheme.kbBackground

        card.backgroundColor = XNTheme.cream
        card.layer.cornerRadius = 14
        card.layer.borderWidth = 1
        card.clipsToBounds = true
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        // header: logo + 小宁翻译, close on the right
        let header = UIView()
        header.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(header)
        let logo = LogoView(); logo.translatesAutoresizingMaskIntoConstraints = false
        title.text = "小宁翻译"
        title.font = XNTheme.font(14, .semibold)
        title.textColor = XNTheme.ink
        let titleRow = UIStackView(arrangedSubviews: [logo, title])
        titleRow.spacing = 6; titleRow.alignment = .center
        titleRow.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(titleRow)
        let close = UIButton(type: .system)
        close.setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)), for: .normal)
        close.tintColor = XNTheme.muted
        close.addTarget(self, action: #selector(tapClose), for: .touchUpInside)
        close.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(close)
        let hl = line(); header.addSubview(hl)

        scroll.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(scroll)
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        stack.addArrangedSubview(section("译文", transLabel))
        stack.addArrangedSubview(line())
        stack.addArrangedSubview(section("对方想表达", meaningLabel))
        stack.addArrangedSubview(line())
        stack.addArrangedSubview(replySection())

        for (b, t, primary) in [(fillButton, "填入回复", true), (copyButton, "复制", false)] {
            b.setTitle(t, for: .normal)
            b.titleLabel?.font = XNTheme.font(15, primary ? .medium : .regular)
            b.setTitleColor(primary ? .white : XNTheme.ink, for: .normal)
            b.backgroundColor = primary ? XNTheme.clay : XNTheme.cream
            b.layer.cornerRadius = 10
            b.layer.borderWidth = primary ? 0 : 1
            b.isEnabled = false
            b.alpha = 0.5
        }
        fillButton.addTarget(self, action: #selector(tapFill), for: .touchUpInside)
        copyButton.addTarget(self, action: #selector(tapCopy), for: .touchUpInside)
        let buttons = UIStackView(arrangedSubviews: [fillButton, copyButton])
        buttons.spacing = 8; buttons.distribution = .fillEqually
        buttons.translatesAutoresizingMaskIntoConstraints = false
        addSubview(buttons)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -8),
            buttons.leadingAnchor.constraint(equalTo: leadingAnchor),
            buttons.trailingAnchor.constraint(equalTo: trailingAnchor),
            buttons.bottomAnchor.constraint(equalTo: bottomAnchor),
            buttons.heightAnchor.constraint(equalToConstant: 40),

            header.topAnchor.constraint(equalTo: card.topAnchor),
            header.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 38),
            titleRow.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            titleRow.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            logo.widthAnchor.constraint(equalToConstant: 20), logo.heightAnchor.constraint(equalToConstant: 20),
            close.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -8),
            close.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            close.widthAnchor.constraint(equalToConstant: 32), close.heightAnchor.constraint(equalToConstant: 32),
            hl.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            hl.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            hl.bottomAnchor.constraint(equalTo: header.bottomAnchor),

            scroll.topAnchor.constraint(equalTo: header.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor),
        ])
        transLabel.text = "翻译中…"
        transLabel.textColor = XNTheme.muted
        applyBorders()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func line() -> UIView {
        let v = UIView(); v.backgroundColor = XNTheme.line
        v.translatesAutoresizingMaskIntoConstraints = false
        v.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale).isActive = true
        return v
    }

    private func caption(_ s: String) -> UILabel {
        let l = UILabel(); l.text = s; l.font = XNTheme.font(11.5); l.textColor = XNTheme.muted; l.textAlignment = .center
        return l
    }

    private func section(_ name: String, _ body: UILabel) -> UIView {
        body.font = XNTheme.font(14.5)
        body.textColor = XNTheme.ink
        body.textAlignment = .center
        body.numberOfLines = 0
        let s = UIStackView(arrangedSubviews: [caption(name), body])
        s.axis = .vertical; s.spacing = 4
        s.isLayoutMarginsRelativeArrangement = true
        s.layoutMargins = UIEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)
        return s
    }

    private func replySection() -> UIView {
        replyLabel.font = XNTheme.font(14.5)
        replyLabel.textColor = XNTheme.ink
        replyLabel.textAlignment = .center
        replyLabel.numberOfLines = 0
        let box = UIView()
        box.backgroundColor = XNTheme.field
        box.layer.cornerRadius = 10
        box.layer.borderWidth = 1
        box.tag = 99
        replyLabel.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(replyLabel)
        NSLayoutConstraint.activate([
            replyLabel.topAnchor.constraint(equalTo: box.topAnchor, constant: 10),
            replyLabel.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -10),
            replyLabel.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
            replyLabel.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -12),
        ])
        box.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(toggleChinese)))
        noteLabel.font = XNTheme.font(11.5)
        noteLabel.textColor = XNTheme.muted
        noteLabel.textAlignment = .center
        noteLabel.isUserInteractionEnabled = true
        noteLabel.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(toggleChinese)))
        let s = UIStackView(arrangedSubviews: [caption("建议回复"), box, noteLabel])
        s.axis = .vertical; s.spacing = 6
        s.isLayoutMarginsRelativeArrangement = true
        s.layoutMargins = UIEdgeInsets(top: 10, left: 14, bottom: 12, right: 14)
        return s
    }

    func update(raw: String, done: Bool) {
        result = ReadResult(raw)
        transLabel.textColor = XNTheme.ink
        transLabel.text = result.translation.isEmpty ? "翻译中…" : result.translation
        meaningLabel.text = result.meaning.isEmpty ? " " : result.meaning
        replyLabel.text = showingChinese && !result.replyZh.isEmpty ? result.replyZh : (result.reply.isEmpty ? " " : result.reply)
        noteLabel.text = done ? (showingChinese ? "点按查看原文" : "参考了电脑上的 Intercom 知识 · 点按查看中文") : "生成中…"
        let ready = done && !result.reply.isEmpty
        [fillButton, copyButton].forEach { $0.isEnabled = ready; $0.alpha = ready ? 1 : 0.5 }
    }

    func fail(_ message: String) {
        transLabel.text = message
        transLabel.textColor = XNTheme.clayText
        noteLabel.text = ""
    }

    @objc private func toggleChinese() {
        guard !result.replyZh.isEmpty else { return }
        showingChinese.toggle()
        update(raw: rawFrom(result), done: true)
    }
    private func rawFrom(_ r: ReadResult) -> String {
        "【译文】\n\(r.translation)\n【对方想表达】\n\(r.meaning)\n【建议回复】\n\(r.reply)\n（中文：\(r.replyZh)）"
    }

    @objc private func tapClose() { onClose?() }
    @objc private func tapFill() { onFill?(result.reply) }
    @objc private func tapCopy() { onCopy?(result.reply) }

    private func applyBorders() {
        let c = XNTheme.line.resolvedColor(with: traitCollection).cgColor
        card.layer.borderColor = c
        copyButton.layer.borderColor = c
        stack.viewWithTag(99)?.layer.borderColor = c
    }
    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        applyBorders()
    }
}

/// 「其他语言」: 20 languages, most recently used first.
final class LanguagePickerView: UIView {
    var onPick: ((String) -> Void)?
    var onClose: (() -> Void)?

    static let all: [(String, String)] = [
        ("Spanish", "西班牙语"), ("Portuguese (Brazil)", "葡萄牙语"), ("Russian", "俄语"), ("Japanese", "日语"),
        ("Korean", "韩语"), ("Vietnamese", "越南语"), ("Thai", "泰语"), ("Indonesian", "印尼语"),
        ("Arabic", "阿拉伯语"), ("Turkish", "土耳其语"), ("French", "法语"), ("German", "德语"),
        ("Italian", "意大利语"), ("Polish", "波兰语"), ("Ukrainian", "乌克兰语"), ("Persian", "波斯语"),
        ("Hindi", "印地语"), ("Traditional Chinese", "繁体中文"), ("Simplified Chinese", "简体中文"), ("English", "英语"),
    ]

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = XNTheme.kbBackground
        let recent = UserDefaults.standard.stringArray(forKey: "xn.recentLangs") ?? []
        let ordered = recent.compactMap { r in Self.all.first { $0.0 == r } } + Self.all.filter { !recent.contains($0.0) }

        let panel = UIView()
        panel.backgroundColor = XNTheme.cream
        panel.layer.cornerRadius = 14
        panel.layer.borderWidth = 1
        panel.layer.borderColor = XNTheme.line.resolvedColor(with: traitCollection).cgColor
        panel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(scroll)
        let grid = UIStackView()
        grid.axis = .vertical; grid.spacing = 7
        grid.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(grid)
        var row: UIStackView?
        for (i, l) in ordered.enumerated() {
            if i % 3 == 0 { row = UIStackView(); row!.spacing = 7; row!.distribution = .fillEqually; grid.addArrangedSubview(row!) }
            let b = UIButton(type: .custom)
            b.setTitle(l.1, for: .normal)
            b.titleLabel?.font = XNTheme.font(14, i == 0 && !recent.isEmpty ? .semibold : .regular)
            b.setTitleColor(i == 0 && !recent.isEmpty ? XNTheme.clayText : XNTheme.ink, for: .normal)
            b.backgroundColor = XNTheme.field
            b.layer.cornerRadius = 8
            b.layer.borderWidth = 1
            b.layer.borderColor = (i == 0 && !recent.isEmpty ? XNTheme.clay : XNTheme.line).resolvedColor(with: traitCollection).cgColor
            b.heightAnchor.constraint(equalToConstant: 36).isActive = true
            b.accessibilityIdentifier = l.0
            b.addTarget(self, action: #selector(pick(_:)), for: .touchUpInside)
            row!.addArrangedSubview(b)
        }
        let back = UIButton(type: .custom)
        back.setTitle("返回键盘", for: .normal)
        back.titleLabel?.font = XNTheme.font(15)
        back.setTitleColor(XNTheme.ink, for: .normal)
        back.backgroundColor = XNTheme.cream
        back.layer.cornerRadius = 10
        back.layer.borderWidth = 1
        back.layer.borderColor = XNTheme.line.resolvedColor(with: traitCollection).cgColor
        back.addTarget(self, action: #selector(close), for: .touchUpInside)
        back.translatesAutoresizingMaskIntoConstraints = false
        addSubview(back)
        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: topAnchor),
            panel.leadingAnchor.constraint(equalTo: leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: trailingAnchor),
            panel.bottomAnchor.constraint(equalTo: back.topAnchor, constant: -8),
            back.leadingAnchor.constraint(equalTo: leadingAnchor),
            back.trailingAnchor.constraint(equalTo: trailingAnchor),
            back.bottomAnchor.constraint(equalTo: bottomAnchor),
            back.heightAnchor.constraint(equalToConstant: 40),
            scroll.topAnchor.constraint(equalTo: panel.topAnchor, constant: 10),
            scroll.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -10),
            scroll.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 10),
            scroll.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -10),
            grid.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            grid.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            grid.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func pick(_ b: UIButton) {
        guard let lang = b.accessibilityIdentifier else { return }
        var recent = UserDefaults.standard.stringArray(forKey: "xn.recentLangs") ?? []
        recent.removeAll { $0 == lang }
        recent.insert(lang, at: 0)
        UserDefaults.standard.set(Array(recent.prefix(5)), forKey: "xn.recentLangs")
        onPick?(lang)
    }
    @objc private func close() { onClose?() }
}
