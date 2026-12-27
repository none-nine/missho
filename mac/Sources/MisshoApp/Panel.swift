import AppKit

/// 設定・一覧・「Missho:Mについて」の窓の、共通の部分。開いたときに初めて作り、一番下に「閉じる」を置く
class Panel: NSObject, NSWindowDelegate {
    let engine: Engine
    private(set) var window: NSWindow?
    private let title: String
    private var page: NSView?
    private var pageHeight: NSLayoutConstraint?
    /// 窓を置ける範囲（メニューバーと Dock を除く）。試験では小さい画面に替える
    static var visibleFrame: (NSWindow) -> NSRect = { ($0.screen ?? NSScreen.main)?.visibleFrame ?? .infinite }

    init(engine: Engine, title: String) {
        (self.engine, self.title) = (engine, title)
        super.init()
    }

    /// 窓の中身。最初に開いたときに1回だけ呼ぶ
    func body() -> NSView { NSView() }
    /// 「閉じる」の左に並べるもの
    func footer() -> [NSView] { [] }
    /// 一番下に「閉じる」を置くか
    var hasClose: Bool { true }
    /// 閉じたとき
    func closed() {}
    /// 今の状態を表示に写す
    func update() {}

    func show() {
        let isNew = window == nil
        let window = self.window ?? make()
        self.window = window
        refresh()
        if isNew { window.center() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if isNew { window.makeFirstResponder(nil) } // 数の欄が選ばれたままだと、うっかり打って値を変えてしまう
    }

    /// 開いていれば、最新の状態にする
    func refreshIfVisible() {
        if window?.isVisible == true { refresh() }
    }

    func refresh() {
        update()
        // 中身に合わせて大きさを変える。画面に入りきらない分はスクロールで見せ、下のボタンはいつも見えるようにする
        guard let window, let content = window.contentView, let page, let pageHeight else { return }
        let visible = Self.visibleFrame(window)
        pageHeight.constant = page.fittingSize.height
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: content.fittingSize))
        let over = frame.height - visible.height
        if over > 0 {
            pageHeight.constant -= over
            frame.size.height -= over
        }
        guard frame.size != window.frame.size else { return }
        // 上の端は動かさない。画面の下に出てしまうときだけ、上へずらす
        frame.origin = NSPoint(x: window.frame.minX, y: max(window.frame.maxY - frame.height, visible.minY))
        window.setFrame(frame, display: true)
    }

    private func make() -> NSWindow {
        let content = NSView()
        let body = body(), left = Parts.row(footer())
        let close = Parts.button("button.close", self, #selector(closeWindow))
        close.keyEquivalent = "\u{1b}" // Esc でも閉じる
        let scroll = NSScrollView()
        scroll.contentView = TopClipView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay // 中身の幅を取らない形
        scroll.documentView = body
        body.translatesAutoresizingMaskIntoConstraints = false
        let height = scroll.heightAnchor.constraint(equalToConstant: 100)
        (page, pageHeight) = (body, height)
        for view in hasClose ? [scroll, left, close] : [scroll] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            body.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            body.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            scroll.widthAnchor.constraint(equalTo: body.widthAnchor),
            height,
            scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
        ])
        NSLayoutConstraint.activate(!hasClose ? [scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20)] : [
            close.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 30),
            close.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            close.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            left.centerYAnchor.constraint(equalTo: close.centerYAnchor),
            left.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            left.trailingAnchor.constraint(lessThanOrEqualTo: close.leadingAnchor, constant: -12),
        ])
        let window = PanelWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.title = title
        window.contentView = content
        window.isReleasedWhenClosed = false
        window.delegate = self
        return window
    }

    func windowWillClose(_ notification: Notification) {
        window?.makeFirstResponder(nil) // 入力中の値を決める
        closed()
    }

    @objc private func closeWindow() { window?.close() }
}

/// 入力中に欄の外を押したら、入力を終える（標準では、別の欄を選ぶまで入力中のまま）
private final class PanelWindow: NSWindow {
    override func sendEvent(_ event: NSEvent) {
        super.sendEvent(event) // 先に終えると、エラーの行が出てボタンの位置が動き、押し損なう
        guard event.type == .leftMouseDown, let editor = firstResponder as? NSTextView, editor.isFieldEditor,
              let field = editor.delegate as? NSView,
              !field.bounds.contains(field.convert(event.locationInWindow, from: nil)) else { return }
        makeFirstResponder(nil)
    }
}

/// 上から並べるための土台（標準では下が基準になる）
private final class TopClipView: NSClipView {
    override var isFlipped: Bool { true }
}

/// 窓の部品
enum Parts {
    static func button(_ key: String, _ target: AnyObject? = nil, _ action: Selector? = nil) -> NSButton {
        let button = NSButton(title: text(key), target: target, action: action)
        button.isEnabled = action != nil // 操作のないものは押せない
        return button
    }

    static func label(_ words: String, bold: Bool = false) -> NSTextField {
        let label = NSTextField(labelWithString: words)
        if bold { label.font = .systemFont(ofSize: 14, weight: .bold) }
        return label
    }

    /// 絵の付いた見出し
    static func heading(_ words: String, symbol: String) -> NSView {
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .bold))
        icon.contentTintColor = .labelColor
        let heading = row([icon, label(words, bold: true)])
        heading.alignment = .centerY
        heading.spacing = 6
        return heading
    }

    /// 説明の小さい文。幅が足りなければ折り返す
    static func small(_ words: String, width: CGFloat = 310) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: words)
        label.isSelectable = false
        label.widthAnchor.constraint(lessThanOrEqualToConstant: width).isActive = true
        label.preferredMaxLayoutWidth = width
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        return label
    }

    /// 警告の文字の色。標準のオレンジは、明るい背景では薄くて読みにくいので、濃くする
    private static let warning = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .systemOrange
            : NSColor(srgbRed: 0x9A / 255, green: 0x4B / 255, blue: 0, alpha: 1)
    }

    /// 「登録がない」など、気づいてほしいこと
    static func notice(_ words: String, width: CGFloat = 310) -> NSTextField {
        let label = small(words, width: width)
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        label.textColor = warning
        return label
    }

    static func separator(width: CGFloat) -> NSView {
        let line = NSBox()
        line.boxType = .separator
        line.widthAnchor.constraint(equalToConstant: width).isActive = true
        return line
    }

    static func column(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        return stack
    }

    static func row(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.alignment = .firstBaseline
        stack.setHuggingPriority(.required, for: .horizontal) // 部品の間を広げない
        return stack
    }

    /// 左に名前、右に中身。左の幅を決めて、上下の区切りで文の始まりをそろえる
    static func grid(_ rows: [(String, NSView)], width: CGFloat) -> NSGridView {
        let grid = NSGridView(views: rows.map { [label(text($0.0)), $0.1] })
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 0).width = width
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = 16
        grid.columnSpacing = 14
        return grid
    }
}
