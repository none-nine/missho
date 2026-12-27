import AppKit
import MisshoCore
import ServiceManagement

/// 設定の窓。1画面に全部並べる
final class SettingsWindow: Panel {
    private(set) lazy var phones = PhonesPanel(engine: engine)
    private(set) lazy var networks = NetworksPanel(engine: engine)
    private(set) lazy var register = RegisterPanel(engine: engine)
    private lazy var log = LogPanel(engine: engine)
    private lazy var about = AboutPanel(engine: engine)

    private let width: CGFloat = 470
    private let phoneNotice = Parts.notice("", width: 400)
    private let phoneCount = Parts.label("")
    private let login = NSButton(checkboxWithTitle: text("settings.login.check"), target: nil, action: nil)
    private let approval = Parts.small(text("settings.login.approval"))
    private lazy var openSystem = Parts.button("settings.login.open", self, #selector(openLoginItems))
    private let autosend = NSButton(checkboxWithTitle: text("menu.autosend"), target: nil, action: nil)
    private let protect = NSButton(checkboxWithTitle: text("settings.protect.check"), target: nil, action: nil)
    private let network = Parts.label("")
    private let networkNotice = Parts.notice(text("network.empty"))
    private(set) lazy var main = RegisterButton(engine: engine, register: register)
    private let sizeNote = Parts.small("")
    private lazy var lifetime = NumberField(Engine.minutesRange, name: "settings.lifetime", unit: "settings.lifetime.unit",
                                            get: { [engine] in engine.minutes }, set: { [engine] in engine.minutes = $0 })
    private lazy var size = NumberField(Engine.kilobytesRange, name: "settings.size", unit: "settings.size.unit",
                                        get: { [engine] in engine.kilobytes }, set: { [engine] in engine.kilobytes = $0 })
    private lazy var port = NumberField(Engine.portRange, name: "settings.port", unit: "settings.port.unit",
                                        get: { [engine] in engine.port }, set: { [weak self] in self?.changePort($0) })
    private lazy var addNetwork = Parts.button("settings.network.add", self, #selector(pressAddNetwork))
    private lazy var resetPort = Parts.button("settings.port.reset", self, #selector(pressResetPort))

    init(engine: Engine) {
        super.init(engine: engine, title: text("settings.title"))
        for (box, action) in [(login, #selector(changeLogin)), (autosend, #selector(changeAutosend)), (protect, #selector(changeProtect))] {
            box.target = self
            box.action = action
        }
    }

    // ---- 窓の中身 ----

    override func body() -> NSView {
        let stack = Parts.column([])
        stack.spacing = 14
        stack.addArrangedSubview(phonePart())
        for (name, symbol, part) in [("settings.general", "gearshape", generalPart()), ("settings.network", "network", networkPart())] {
            for view in [Parts.separator(width: width), Parts.heading(text(name), symbol: symbol), part] { stack.addArrangedSubview(view) }
        }
        return stack
    }

    override func footer() -> [NSView] {
        [Parts.button("settings.log", self, #selector(openLog)), Parts.button("settings.about", self, #selector(openAbout))]
    }

    private func phonePart() -> NSView {
        let phones = Parts.row([phoneCount, listButton("settings.phone.list", "phones.title", #selector(openPhones))])
        let part = Parts.column([phoneNotice, main.button, main.note, phones])
        part.alignment = .centerX
        part.setCustomSpacing(18, after: main.button)
        part.setCustomSpacing(18, after: main.note)
        part.widthAnchor.constraint(equalToConstant: width).isActive = true
        return part
    }

    /// 「一覧を見る…」は2つあるので、読み上げでは何の一覧かも伝える
    private func listButton(_ key: String, _ list: String, _ action: Selector) -> NSButton {
        let button = Parts.button(key, self, action)
        button.setAccessibilityLabel(text("list.speech", text(list), text(key)))
        return button
    }

    private func generalPart() -> NSView {
        let lifetime = Parts.column([self.lifetime.view, Parts.small(text("settings.lifetime.detail"))])
        let size = Parts.column([self.size.view, sizeNote])
        let protection = Parts.column([protect, Parts.small(text("settings.protect.detail"))])
        for box in [lifetime, size, protection] { box.spacing = 5 }
        return Parts.grid([("settings.login", Parts.column([login, approval, openSystem])), ("settings.copy", autosend),
                           ("settings.lifetime", lifetime), ("settings.size", size),
                           ("settings.protect", protection)], width: 140)
    }

    /// 送れる量を文字数の目安にする。日本語は1文字がおよそ3バイト、英数字は1バイト
    private func sizeInLetters(kilobytes: Int) -> String {
        let unit = Double(text("settings.size.step"))! // 日本語は「万」、英語は thousand で数える
        func rounded(_ letters: Int) -> String {
            let value = Double(letters) / unit
            return value >= 10 || value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
        }
        return text("settings.size.about", rounded(kilobytes * 1000 / 3), rounded(kilobytes * 1000))
    }

    private func networkPart() -> NSView {
        resetPort.title = text("settings.port.reset", String(engine.defaultPort))
        let port = Parts.column([self.port.view, Parts.small(text("settings.port.warning")), resetPort])
        let list = Parts.column([networkNotice, Parts.row([addNetwork, listButton("settings.network.list", "network.title", #selector(openNetworks))])])
        return Parts.grid([("settings.network.state", network), ("network.title", list), ("settings.port", port)], width: 140)
    }

    // ---- 表示 ----

    override func update() {
        let count = engine.registered?.count
        phoneNotice.stringValue = text("phones.empty")
        phoneNotice.isHidden = count != 0
        phoneCount.stringValue = text("settings.phone.count", count ?? 0)
        main.update()
        for field in [lifetime, size, port] { field.update() }
        sizeNote.stringValue = sizeInLetters(kilobytes: engine.kilobytes)
        resetPort.isEnabled = engine.port != engine.defaultPort

        let item = engine.place.loginItem
        login.state = item.isOn ? .on : .off
        approval.isHidden = !item.needsApproval
        openSystem.isHidden = !item.needsApproval
        autosend.state = engine.autosend ? .on : .off
        protect.state = engine.isProtected ? .on : .off

        switch engine.home {
        case .home: network.stringValue = text("settings.network.home")
        case .away: network.stringValue = text("settings.network.away")
        case .unknown: network.stringValue = text("settings.network.unknown")
        case .noHome: network.stringValue = text("settings.network.none")
        case nil: network.stringValue = text("settings.network.stopped")
        }
        networkNotice.isHidden = !engine.networks.isEmpty
        addNetwork.isHidden = main.untrusted == nil
    }

    override func closed() {
        for field in [lifetime, size, port] { field.clear() }
    }

    // ---- 操作 ----

    @objc private func openPhones() { phones.show() }
    @objc private func openNetworks() { networks.show() }
    @objc private func openAbout() { about.show() }

    @objc private func pressAddNetwork() { main.trustOnly() }

    @objc private func pressResetPort() {
        port.clear()
        changePort(engine.defaultPort)
        resetPort.state = .off // 押している途中で押せなくなるので、押された印が残る
    }

    @objc private func changeLogin() {
        do {
            try engine.place.loginItem.set(login.state == .on)
        } catch {
            Dialog.tell(text("settings.login.failed"), error.localizedDescription)
        }
        refresh() // 変えられなかったときは、表示を元に戻す
    }

    @objc private func openLoginItems() { SMAppService.openSystemSettingsLoginItems() }
    private func changePort(_ port: Int) { engine.guarded("settings.protect.port") { [engine] in engine.port = port } }
    @objc private func changeProtect() { engine.setProtected(protect.state == .on) }
    @objc private func changeAutosend() { engine.autosend = autosend.state == .on }

    @objc private func openLog() { log.show() }
}
