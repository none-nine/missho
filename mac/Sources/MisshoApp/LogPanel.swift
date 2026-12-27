import AppKit

/// ログの窓。開いている間は、新しい行を足していく
final class LogPanel: Panel {
    private let content = NSTextView(frame: NSRect(x: 0, y: 0, width: 620, height: 380))
    private var timer: Timer?
    private var shownAt: Date? // 表示したときの、ファイルの更新時刻

    init(engine: Engine) { super.init(engine: engine, title: text("log.title")) }

    override func body() -> NSView {
        content.isEditable = false
        content.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        content.textContainerInset = NSSize(width: 6, height: 6)
        content.autoresizingMask = .width
        let scroll = NSScrollView()
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        scroll.documentView = content
        scroll.widthAnchor.constraint(equalToConstant: 620).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: 380).isActive = true
        return scroll
    }

    override func footer() -> [NSView] { [Parts.button("log.export", self, #selector(export))] }

    override func show() {
        super.show()
        content.scrollToEndOfDocument(nil)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard self?.window?.isVisible == true else { return timer.invalidate() } // 閉じたら見るのをやめる
            self?.update()
        }
    }

    override func update() {
        let changedAt = (try? FileManager.default.attributesOfItem(atPath: engine.place.log.path))?[.modificationDate] as? Date
        guard changedAt != shownAt || content.string.isEmpty else { return }
        shownAt = changedAt
        let words = (try? Data(contentsOf: engine.place.log)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        // 一番下を見ているときだけ、新しい行を追いかける。上を読んでいる間は動かさない
        let isAtEnd = content.visibleRect.maxY >= content.bounds.maxY - 20
        content.string = words.isEmpty ? text("log.empty") : words
        content.textColor = .labelColor
        if isAtEnd { content.scrollToEndOfDocument(nil) }
    }

    /// 選んだ場所へ、同じ中身のファイルを書き出す
    @objc private func export() {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        guard let file = Dialog.chooseFile("MisshoM-log-\(day.string(from: Date())).txt") else { return }
        do {
            try Data(contentsOf: engine.place.log).write(to: file, options: .atomic)
        } catch {
            Dialog.tell(text("log.export.failed"), error.localizedDescription)
        }
    }
}
