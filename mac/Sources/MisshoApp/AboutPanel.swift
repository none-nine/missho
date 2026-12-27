import AppKit

/// Missho:Mについて。不具合の報告に貼れるよう、IP・ネットワークや Mac の名前は載せない（Missho:A と同じ決まり）
final class AboutPanel: Panel {
    init(engine: Engine) { super.init(engine: engine, title: text("about.title")) }

    private var facts: [(key: String, value: String)] {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        return [("about.version", Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"),
                ("about.model", Self.model),
                ("about.system", "\(system.majorVersion).\(system.minorVersion)" + (system.patchVersion > 0 ? ".\(system.patchVersion)" : ""))]
    }

    /// 機種の番号（Mac14,3 など）
    private static var model: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var name = [CChar](repeating: 0, count: size + 1)
        return sysctlbyname("hw.model", &name, &size, nil, 0) == 0 ? String(cString: name) : "?"
    }

    override func body() -> NSView {
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.widthAnchor.constraint(equalToConstant: 128).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 128).isActive = true
        let rows = facts.map { fact -> (String, NSView) in
            let value = Parts.label(fact.value)
            value.isSelectable = true // 選んでコピーできる
            return (fact.key, value)
        }
        let name = Parts.label("Missho:M")
        name.font = .systemFont(ofSize: 24, weight: .bold)
        let page = Parts.column([icon, name, Parts.grid(rows, width: 80)])
        page.setCustomSpacing(20, after: name)
        page.alignment = .centerX
        page.widthAnchor.constraint(equalToConstant: 300).isActive = true
        return page
    }

    override func footer() -> [NSView] { [Parts.button("about.copy", self, #selector(copyAll))] }

    @objc private func copyAll() {
        let words = (["Missho:M"] + facts.map { "\(text($0.key)): \($0.value)" }).joined(separator: "\n")
        engine.place.pasteboard.clearContents()
        engine.place.pasteboard.setString(words, forType: .string)
    }
}
