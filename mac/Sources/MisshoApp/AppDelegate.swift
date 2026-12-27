import AppKit
import MisshoCore

/// メニューバーのアイコンとメニュー
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let engine: Engine
    let menu = NSMenu()
    private(set) lazy var settings = SettingsWindow(engine: engine)
    private lazy var startPanel = StartPanel(engine: engine, settings: settings)
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var sending = false // 返事を待つ間は、二重に押せないようにする

    init(engine: Engine) { self.engine = engine }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = KeyMenu.make()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        engine.onChange = { [weak self] in self?.refresh() }
        engine.onRegistered = { [settings] in settings.register.registered($0) }
        engine.onRegistrationExpired = { [settings] in settings.register.expired() }
        refresh()

        // 眠る前に切り、起きたらつながせる。電源断とログアウトの直前も同じ
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.willPowerOffNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [engine] _ in engine.sleep() }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [engine] _ in engine.wake() }

        // 「ログイン時に起動」は、最初に動かしたときだけ自動でオンにする。オフにしたあとは戻さない
        let defaults = engine.place.defaults
        if !defaults.bool(forKey: "loginItemDecided") {
            try? engine.place.loginItem.set(true)
            defaults.set(true, forKey: "loginItemDecided")
        }
        engine.start()
    }

    /// 動いているときに、Finder などからもう一度開かれた。メニューバーのアイコンが隠れていても、設定を開けるようにする
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showPanel()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine.onChange = {}
        engine.stop()
    }

    // ---- 表示 ----

    /// アイコンの名前と、状態の文。アイコンはオン・オフ・その他（「！」付き）の3つだけで、詳しい違いは文で示す
    var look: (icon: String, label: String) {
        switch engine.state {
        case .stopped: return ("menu-off", text("state.stopped"))
        case .starting: return ("menu-off", text("state.starting"))
        case .failed: return ("menu-attention", text("state.failed"))
        case .portInUse: return ("menu-attention", text("state.portInUse", engine.port))
        case .badCertificate: return ("menu-attention", text("state.badCertificate"))
        case .running: break
        }
        switch engine.home {
        case .away: return ("menu-attention", text("state.away"))
        case .unknown: return ("menu-attention", text("state.unknown"))
        case .noHome: return ("menu-attention", text("state.noHome"))
        case nil: return ("menu-off", text("state.starting"))
        case .home where engine.registered?.isEmpty == true: return ("menu-attention", text("state.unregistered"))
        case .home where engine.isClipboardDenied: return ("menu-attention", text("state.denied"))
        case .home:
            switch engine.phones {
            case 0: return ("menu-on", text("state.waiting"))
            case 1: return ("menu-on", text("state.connected"))
            default: return ("menu-on", text("state.connected.many", engine.phones))
            }
        }
    }

    /// 初めて動かしたとき、スマホが1台もなければ、登録するかを1回だけ聞く。
    /// ネットワークにつながっていなければ、つながるまで待つ
    private func welcomeOnce() {
        let defaults = engine.place.defaults
        guard !defaults.bool(forKey: "welcomed"), engine.state == .running, let phones = engine.registered else { return }
        if phones.isEmpty {
            guard let here = engine.here else { return }
            RunLoop.main.perform { [settings] in settings.main.welcome(here) } // 窓を出している間も、ほかの知らせを止めない
        }
        defaults.set(true, forKey: "welcomed")
    }

    private func refresh() {
        if engine.state != .running { sending = false } // 受信を作り直すと、前の返事は来ない
        welcomeOnce()
        let (icon, label) = look
        let image = NSImage(named: icon)
        image?.isTemplate = true // 白黒の切り替えは macOS に任せる
        image?.accessibilityDescription = "Missho:M \(label)"
        statusItem.button?.image = image
        statusItem.button?.toolTip = "Missho:M\n\(label)" + (engine.place.isDebugging ? "\n" + text("menu.debug") : "")
        settings.refreshIfVisible()
        startPanel.closeIfDone()
        for panel in [startPanel, settings.phones, settings.networks, settings.register] { panel.refreshIfVisible() }
    }

    /// メニューを開くたびに、最新の状態で作り直す
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        add(look.label)
        if engine.state == .badCertificate { add(text("menu.remake"), #selector(remakeCertificate)) }
        if engine.isClipboardDenied { add(text("menu.openPrivacy"), #selector(openPrivacy)) }
        if engine.place.isDebugging { add(text("menu.debug")) }
        add(text("menu.lastReceived", describe(engine.lastReceived)))
        add(text("menu.lastSent", describe(engine.lastSent)))
        menu.addItem(.separator())
        add(text("menu.send"), #selector(send), enabled: engine.state == .running && !sending && engine.registered?.isEmpty == false)
        add(text("menu.autosend"), #selector(toggleAutosend)).state = engine.autosend ? .on : .off
        menu.addItem(.separator())
        if engine.state == .stopped {
            add(text("menu.start"), #selector(start))
        } else {
            add(text("menu.stop"), #selector(stop))
        }
        add(text("menu.settings"), #selector(showPanel))
        menu.addItem(.separator())
        add(text("menu.quit"), #selector(quit))
    }

    /// 操作を渡さなければ、押せない説明の行になる
    @discardableResult
    private func add(_ title: String, _ action: Selector? = nil, enabled: Bool = true) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = action != nil && enabled
        menu.addItem(item)
        return item
    }

    private func describe(_ last: Engine.Last?) -> String {
        guard let last else { return text("menu.none") }
        let formatter = DateFormatter()
        formatter.dateStyle = Calendar.current.isDateInToday(last.date) ? .none : .short
        formatter.timeStyle = .medium
        return text("menu.last", formatter.string(from: last.date), last.length)
    }

    // ---- 操作 ----

    /// うまくいけば黙って、だめなときだけ知らせる
    @objc private func send() {
        sending = true
        engine.sendNow { [weak self] problem in
            self?.sending = false
            guard let problem else { return }
            if case .noPhone = problem { return Dialog.tell(text("send.noPhone"), text("send.noPhone.detail")) } // このあとつながれば届く
            let reason: String
            switch problem {
            case .concealed: reason = text("send.concealed")
            case .unreadable: reason = text("send.unreadable")
            case .empty: reason = text("send.empty")
            case .tooLarge(let size): reason = text("send.tooLarge", size)
            case .noPhone: return
            case .phoneIsNewer: reason = text("send.phoneIsNewer")
            case .phoneFailed: reason = text("send.phoneFailed")
            case .noAnswer: reason = text("send.noAnswer")
            }
            Dialog.tell(text("send.failed"), reason)
        }
    }

    /// システム設定の「プライバシーとセキュリティ」の「ほかのアプリからペースト」
    @objc private func openPrivacy() {
        engine.place.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard")!)
    }

    @objc private func remakeCertificate() {
        guard Dialog.ask(text("remake.title"), text("remake.detail"), yes: text("remake.yes")) else { return }
        engine.guarded("settings.protect.certificate") { [engine] in
            if !engine.remakeCertificate() { Dialog.tell(text("remake.failed")) }
        }
    }

    @objc private func toggleAutosend() { engine.autosend.toggle() }
    @objc private func start() { engine.start() }

    @objc private func stop() {
        sending = false // 止めると、返事は来ない
        engine.stop()
    }

    /// openSettings という名前にすると、macOS が項目に歯車の絵を付け、ほかの項目まで字下げされる
    @objc private func showPanel() {
        if startPanel.isNeeded, settings.window?.isVisible != true { startPanel.show() } else { settings.show() }
    }
    @objc private func quit() { NSApp.terminate(nil) }
}
