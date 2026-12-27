import AppKit

/// 窓の中で ⌘C・⌘V・⌘A・⌘W などを使えるようにする。Dock に出ないアプリなので、このメニュー自体は画面に出ない
enum KeyMenu {
    static func make() -> NSMenu {
        let keys: [(key: String, action: Selector)] = [
            ("z", Selector(("undo:"))), ("Z", Selector(("redo:"))),
            ("x", #selector(NSText.cut)), ("c", #selector(NSText.copy(_:))), ("v", #selector(NSText.paste)),
            ("a", #selector(NSText.selectAll)), ("w", #selector(NSWindow.performClose)),
        ]
        let menu = NSMenu()
        for (key, action) in keys { menu.addItem(withTitle: key, action: action, keyEquivalent: key) }
        let main = NSMenu()
        main.addItem(NSMenuItem())
        main.items[0].submenu = menu
        return main
    }
}
