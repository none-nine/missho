import AppKit
import MisshoCore

/// 登録のボタンと、押せないときの説明。設定の窓と、何も登録していないときの窓で使う
final class RegisterButton: NSObject {
    let button = Parts.button("settings.phone.add")
    let note = Parts.small("", width: 400)
    /// ネットワークの追加も、まとめて行うか
    private let trustsToo: Bool
    private let engine: Engine
    private let register: RegisterPanel

    init(engine: Engine, register: RegisterPanel, trustsToo: Bool = false) {
        (self.engine, self.register, self.trustsToo) = (engine, register, trustsToo)
        super.init()
        (button.target, button.action) = (self, #selector(press))
        button.controlSize = .large
        button.font = .systemFont(ofSize: 15, weight: .semibold)
        button.isEnabled = false // 状態がわかるまで
        note.isHidden = true
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 240).isActive = true
        button.heightAnchor.constraint(equalToConstant: 36).isActive = true
        note.alignment = .center
    }

    /// 今いる場所が信頼するネットワークでなければ、その場所
    var untrusted: CurrentNetwork? { engine.home == nil ? nil : engine.here.flatMap { $0.isTrusted ? nil : $0 } }

    private func place(_ here: CurrentNetwork) -> String { text(here.isWiFi ? "network.wifi" : "network.wired", here.address) }

    /// 登録できない理由。できるなら nil
    private var obstacle: String? {
        switch engine.state {
        case .stopped, .starting: return text("settings.phone.stopped")
        case .failed: return text("settings.phone.failed")
        case .portInUse: return text("settings.phone.portInUse", engine.port)
        case .badCertificate: return text("settings.phone.badCertificate")
        case .running: break
        }
        guard let here = engine.here else { return text("settings.phone.offline") }
        if here.isTrusted || trustsToo { return nil }
        return text(engine.networks.isEmpty ? "settings.phone.noNetwork" : "settings.phone.untrusted")
    }

    func update() {
        // 準備中は一瞬なので、前の表示のままにする（待ち受けできないときは、10秒ごとにここを通る）
        if engine.state == .starting || engine.state == .running && engine.home == nil { return }
        let obstacle = obstacle
        button.title = text(trustsToo && untrusted != nil ? "settings.phone.trustAndAdd" : "settings.phone.add")
        button.isEnabled = obstacle == nil
        note.stringValue = obstacle ?? ""
        note.isHidden = obstacle == nil
    }

    @objc private func press() {
        guard let here = engine.here else { return }
        if (engine.registered?.count ?? 0) >= Receiver.phonesLimit { return Dialog.tell(text("register.full"), text("register.full.detail")) }
        if here.isTrusted {
            engine.guarded("settings.protect.phone") { [register] in register.show() }
        } else if trustsToo {
            trust(here, "settings.protect.phone") { [register] in register.show() }
        }
    }

    /// 今いる場所を加えるだけ
    func trustOnly() {
        if let here = untrusted { trust(here, "settings.protect.network") { Dialog.tell(text("network.add.done")) } }
    }

    /// 初めて動かしたときの案内。ボタンと同じことを、1つの窓で済ませる
    func welcome(_ here: CurrentNetwork) {
        let (title, yes, no) = (text("welcome.title"), text("welcome.yes"), text("welcome.no")), reason = "settings.protect.phone"
        if here.isTrusted {
            if Dialog.ask(title, text("welcome.detail"), yes: yes, no: no) { engine.guarded(reason) { [register] in register.show() } }
        } else if let name = Dialog.askName(title, text("welcome.detail.trust", place(here)), yes, no, text("network.add.hint")) {
            add(here, name, reason) { [register] in register.show() }
        }
    }

    /// 今いる場所を、信頼するネットワークに加える。うまくいったら next。reason は、本人確認で見せる操作の名前
    private func trust(_ here: CurrentNetwork, _ reason: String, _ next: @escaping () -> Void) {
        guard let name = Dialog.askName(text("network.add"), text("network.add.detail", place(here)), text("network.add.yes"), text("button.cancel"), text("network.add.hint"))
        else { return }
        add(here, name, reason, next)
    }

    private func add(_ here: CurrentNetwork, _ name: String, _ reason: String, _ next: @escaping () -> Void) {
        engine.guarded(reason) { [engine] in
            engine.addNetwork(name: name, expected: here) { problem in
                switch problem {
                case nil: next()
                case .noRouter: Dialog.tell(text("network.add.failed"), text("network.noRouter"))
                case .cannotSave: Dialog.tell(text("network.add.failed"), text("network.cannotSave"))
                case .full: Dialog.tell(text("register.full"), text("network.full.detail"))
                }
            }
        }
    }
}
