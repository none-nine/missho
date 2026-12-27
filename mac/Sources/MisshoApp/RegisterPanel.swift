import AppKit
import MisshoCore

/// QR コードでスマホを登録する窓。開いている間（3分まで）だけ、新しいスマホを受け付ける
final class RegisterPanel: Panel {
    enum State: Equatable {
        case making
        case showing(until: Date)
        case expired
        case done(String)
    }

    private var state = State.making
    private var timer: Timer?
    private let size: CGFloat = 280
    private let guide = Parts.small(text("register.guide"), width: 320)
    private let code = NSImageView()
    private let left = Parts.label("")
    private let result = Parts.label("")
    private lazy var again = Parts.button("register.again", self, #selector(pressAgain))

    init(engine: Engine) { super.init(engine: engine, title: text("register.title")) }

    override func body() -> NSView {
        code.widthAnchor.constraint(equalToConstant: size).isActive = true
        code.heightAnchor.constraint(equalToConstant: size).isActive = true
        code.setAccessibilityLabel(text("register.title"))
        left.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        guide.alignment = .center
        result.font = .systemFont(ofSize: 15, weight: .semibold)
        result.lineBreakMode = .byTruncatingMiddle
        result.widthAnchor.constraint(lessThanOrEqualToConstant: 320).isActive = true
        let page = Parts.column([guide, code, left, result, again])
        page.alignment = .centerX
        page.spacing = 14
        page.widthAnchor.constraint(equalToConstant: 320).isActive = true
        return page
    }

    override func show() {
        super.show()
        begin()
    }

    /// 窓を開いたまま離れることもあるので、出し直すときも本人かを確かめる
    @objc private func pressAgain() { engine.guarded("settings.protect.phone") { [weak self] in self?.begin() } }

    /// 新しい合言葉を作る。前の QR コードは使えなくなる
    private func begin() {
        state = .making
        refresh()
        engine.openRegistration { [weak self] link in
            guard let self, self.window?.isVisible == true else { return }
            guard let link else { return self.end(.expired) }
            self.code.image = QRCode.image(link, size: self.size)
            self.state = .showing(until: Date() + self.engine.registrationTime)
            self.timer?.invalidate()
            self.timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
            self.refresh()
        }
    }

    func registered(_ name: String) { if case .showing = state { end(.done(name)) } }
    func expired() { if case .showing = state { end(.expired) } }

    private func end(_ state: State) {
        timer?.invalidate()
        code.image = nil
        self.state = state
        refresh()
        // 画面を見ていなくてもわかるように、読み上げる
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: result.stringValue, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    override func closed() {
        engine.closeRegistration()
        timer?.invalidate()
        code.image = nil
        state = .expired
    }

    override func update() {
        // 場所を移ったり、止めたりすると、この QR コードではもう登録できない
        if case .showing = state, engine.home != .home { return end(.expired) }
        var isShowing = false
        if case .showing(let until) = state {
            isShowing = true
            let seconds = max(0, Int(until.timeIntervalSinceNow.rounded(.up)))
            left.stringValue = text("register.left", seconds / 60, seconds % 60)
        }
        for view in [guide, code, left] { view.isHidden = !isShowing }
        result.isHidden = isShowing || state == .making
        again.isHidden = state != .expired
        switch state {
        case .done(let name): result.stringValue = text("register.done", name)
        case _ where engine.home == nil: result.stringValue = text("settings.phone.stopped")
        case _ where engine.home == .unknown: result.stringValue = text("settings.phone.offline")
        case _ where engine.home != .home: result.stringValue = text("settings.phone.untrusted")
        default: result.stringValue = text("register.expired")
        }
        again.isEnabled = engine.home == .home // 出しても登録できないときは、押せない
    }
}
