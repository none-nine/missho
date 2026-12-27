import AppKit

/// ネットワークもスマホも登録していないときに、設定の代わりに出す窓。登録と、ふだんの設定へのボタンだけにする
final class StartPanel: Panel {
    private let settings: SettingsWindow
    private lazy var main = RegisterButton(engine: engine, register: settings.register, trustsToo: true)

    init(engine: Engine, settings: SettingsWindow) {
        self.settings = settings
        super.init(engine: engine, title: text("settings.title"))
    }

    /// 何も登録していないか。まだわからない間は false
    var isNeeded: Bool { engine.registered?.isEmpty == true && engine.networks.isEmpty }

    override var hasClose: Bool { false }

    override func body() -> NSView {
        main.button.keyEquivalent = "\r" // 色を付けて目立たせる
        let page = Parts.column([main.button, main.note, Parts.button("settings.all", self, #selector(openSettings))])
        page.alignment = .centerX
        page.spacing = 14
        return page
    }

    override func update() { main.update() }

    /// 登録が済んだら閉じる
    func closeIfDone() {
        if window?.isVisible == true, !isNeeded { window?.close() }
    }

    @objc private func openSettings() {
        window?.close()
        settings.show()
    }
}
