import AppKit
import MisshoCore

/// 登録したものの一覧の窓。1つもなければ、そのことを大きく出す
class ListPanel: Panel {
    private let list = Parts.column([])

    /// 名前と、小さく添える文
    var rows: [(name: String, detail: String)] { [] }
    var emptyText: String { "" }
    /// 何番目のものを外すか
    func remove(_ index: Int) {}

    override func body() -> NSView {
        list.spacing = 12
        list.widthAnchor.constraint(equalToConstant: 340).isActive = true
        return list
    }

    override func update() {
        for view in list.views { view.removeFromSuperview() }
        if rows.isEmpty { return list.addArrangedSubview(Parts.notice(emptyText)) }
        for (index, item) in rows.enumerated() {
            let name = Parts.label(item.name)
            name.lineBreakMode = .byTruncatingTail
            name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let words = Parts.column([name, Parts.small(item.detail, width: 220)])
            words.spacing = 2
            // 止めている間は、登録を変えられない
            let button = Parts.button("settings.remove", self, engine.state == .running ? #selector(pressed) : nil)
            button.setAccessibilityLabel(text("list.speech", item.name, text("settings.remove"))) // 読み上げで、どれのボタンかわかるように
            button.tag = index
            let gap = NSView() // 名前を左、ボタンを右の端に寄せる
            let row = NSStackView(views: [words, gap, button])
            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }
    }

    @objc private func pressed(_ button: NSButton) { remove(button.tag) }

    static func day(_ date: Date) -> String {
        text("list.added", DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .none))
    }
}

/// 登録済みのスマホ
final class PhonesPanel: ListPanel {
    init(engine: Engine) { super.init(engine: engine, title: text("phones.title")) }
    override var rows: [(name: String, detail: String)] { (engine.registered ?? []).map { ($0.name, Self.day($0.added)) } }
    override var emptyText: String { text("phones.empty") }

    override func remove(_ index: Int) {
        guard let phone = engine.registered?[index],
              Dialog.ask(text("phones.remove", phone.name), text("phones.remove.detail"), yes: text("remove.yes")) else { return }
        engine.guarded("settings.protect.phone.remove") { [engine] in
            engine.removePhone(phone) { if !$0 { Dialog.tell(text("remove.failed")) } }
        }
    }
}

/// 信頼するネットワーク
final class NetworksPanel: ListPanel {
    init(engine: Engine) { super.init(engine: engine, title: text("network.title")) }

    override var rows: [(name: String, detail: String)] {
        engine.networks.enumerated().map { index, network in
            (Self.name(network, index), network.router == engine.here?.router ? text("network.here") : Self.day(network.added))
        }
    }
    override var emptyText: String { text("network.empty") }

    private static func name(_ network: TrustedNetwork, _ index: Int) -> String {
        network.name.isEmpty ? text("network.name", index + 1) : network.name
    }

    override func remove(_ index: Int) {
        let network = engine.networks[index]
        guard Dialog.ask(text("network.remove", Self.name(network, index)), text("network.remove.detail"), yes: text("remove.yes"))
        else { return }
        engine.guarded("settings.protect.network.remove") { [engine] in
            engine.removeNetwork(network) { if !$0 { Dialog.tell(text("remove.failed")) } }
        }
    }
}
