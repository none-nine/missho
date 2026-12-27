#if DEBUG
import AppKit
import MisshoCore

/// 試しに動かすときの差し替え。環境変数 MISSHO_TRIAL_FOLDER があるときだけ使い、完成版には入らない。
/// 本物の設定・クリップボード・ログイン項目には触れず、この Mac の中だけで待ち受ける。
/// 標準入力の1行ずつの指示で操作する:
/// 初めてのときの案内は、環境変数 MISSHO_TRIAL_WELCOME が yes・no（その答えを返す）・show（本物の窓を出す）のときだけ出す。
/// MISSHO_TRIAL_SEALED=yes なら、登録のデータを普段と同じく暗号にする。
/// MISSHO_TRIAL_NETWORK=none なら、つながっていない状態で始める:
///   menu  settings（窓の中身）  click 項目の名前  press 窓の部品の名前  answer yes|no  owner yes|no（本人確認の結果）
///   screen 高さ（小さい画面のつもりにする）  scroll（一番下まで）  size（窓と中身の高さ）
///   edit 欄の名前 値（入力中のままにする）  tap（窓の何もない所を押す）
///   window 見る窓の題名（最初は設定）  name 付ける名前  type 欄の名前 値  link（窓の QR コードを読み取る）    copy 文章  paste  network home|away|none  approval on|off  deny on|off（クリップボードの読み取りの拒否）  picture 出力先.png  sleep  wake
///   reopen（もう一度開いたとき）  key 文字（⌘ と一緒に）  speech（ボタンの読み上げの名前）  light・dark（窓の外観）
struct Trial {
    /// 番号を変えれば、いくつか同時に動かせる
    private static let port = ProcessInfo.processInfo.environment["MISSHO_TRIAL_PORT"].flatMap(UInt16.init) ?? 8767
    private static let board = NSPasteboard(name: .init("local.missho.trial.\(port)"))
    private static let clipboard = TrialClipboard(board)
    private static let network = TrialNetwork()
    private static let loginItem = TrialLoginItem()
    private static var answer = true
    private static var name = ""
    private static var isOwner = true
    private static var title = text("settings.title")
    private static var window: NSWindow? { NSApp.windows.first { $0.title == title && $0.isVisible } }
    let place: Place

    init?() {
        guard let path = ProcessInfo.processInfo.environment["MISSHO_TRIAL_FOLDER"] else { return nil }
        setvbuf(stdout, nil, _IOLBF, 0)
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        func file(_ name: String) -> URL { folder.appendingPathComponent(name) }
        var place = Place(files: .init(folder: folder, isSealed: ProcessInfo.processInfo.environment["MISSHO_TRIAL_SEALED"] == "yes"),
                          log: file("log"), detail: file("detail"), detailSwitch: file("detail-on"))
        place.options.port = Self.port
        place.options.host = .loopback
        place.options.networkInterval = 1
        place.parts.clipboard = Self.clipboard
        place.parts.network = Self.network
        place.parts.macName = { "試しのMac" }
        place.parts.announcer = SilentAnnouncer()
        place.parts.isDisplayAsleep = { false }
        place.defaults = UserDefaults(suiteName: "local.missho.trial.settings.\(Self.port)")!
        place.defaults.removePersistentDomain(forName: "local.missho.trial.settings.\(Self.port)")
        place.loginItem = Self.loginItem
        place.pasteboard = Self.board
        place.open = { print("設定を開く: \($0)") }
        place.confirm = { reason, done in
            print("本人確認: \(reason)")
            done(Self.isOwner)
        }
        if let time = ProcessInfo.processInfo.environment["MISSHO_TRIAL_REGISTRATION"] { place.options.registration = Double(time)! }
        self.place = place
        if ProcessInfo.processInfo.environment["MISSHO_TRIAL_NETWORK"] == "none" { Self.network.router = nil }
        let welcome = ProcessInfo.processInfo.environment["MISSHO_TRIAL_WELCOME"]
        place.defaults.set(welcome == nil, forKey: "welcomed")
        Self.answer = welcome != "no"
        if welcome == "show" { return }
        Dialog.show = { message, detail, yes, no in
            print("窓: \(message) / \(detail.replacingOccurrences(of: "\n", with: " ")) / \(yes ?? "OK")")
            return Self.answer
        }
        Dialog.askName = { message, detail, yes, no, hint in
            print("窓: \(message) / \(detail.replacingOccurrences(of: "\n", with: " ")) / \(yes) / \(hint)")
            return Self.answer ? Self.name : nil
        }
        Dialog.chooseFile = { name in
            print("書き出し: \(name)")
            return Self.answer ? folder.appendingPathComponent("exported") : nil
        }
    }

    static func start() -> Trial {
        guard let trial = Trial() else {
            print("環境変数 MISSHO_TRIAL_FOLDER が要ります")
            exit(2)
        }
        return trial
    }

    static func listen(to app: AppDelegate) {
        guard ProcessInfo.processInfo.environment["MISSHO_TRIAL_FOLDER"] != nil else { return }
        Thread.detachNewThread {
            while let line = readLine() { DispatchQueue.main.async { run(line, app) } }
        }
    }

    private static func run(_ line: String, _ app: AppDelegate) {
        let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
        let value = parts.count > 1 ? parts[1] : ""
        switch parts[0] {
        case "menu":
            app.menuNeedsUpdate(app.menu)
            print("アイコン: \(app.look.icon) \(NSImage(named: app.look.icon)?.representations.count ?? 0)")
            for item in app.menu.items where !item.isSeparatorItem {
                print("項目: \(item.image == nil ? "" : "絵つき ")\(item.isEnabled ? "○" : "－")\(item.state == .on ? "✓" : " ") \(item.title)")
            }
            print("おわり")
        case "click":
            app.menuNeedsUpdate(app.menu)
            guard let index = app.menu.items.firstIndex(where: { $0.title == value && $0.isEnabled }) else { return print("押せない: \(value)") }
            app.menu.performActionForItem(at: index)
        case "settings":
            describe(window?.contentView)
            print("おわり")
        case "press":
            // 同じ名前が2つあるときは「名前 2」で2つ目
            let words = value.split(separator: " ").map(String.init), last = words.count > 1 ? Int(words.last!) : nil
            let number = last ?? 1, name = last == nil ? value : words.dropLast().joined(separator: " ") // 英語の名前には空白がある
            let found = views(window?.contentView).compactMap { $0 as? NSButton }
                .filter { $0.title == name && $0.isEnabled && !$0.isHiddenOrHasHiddenAncestor }
            guard found.count >= number else { return print("押せない: \(value)") }
            let button = found[number - 1]
            button.performClick(nil)
        case "window": title = value
        case "screen": Panel.visibleFrame = { _ in NSRect(x: 0, y: 60, width: 1000, height: Double(value) ?? 0) }
        case "scroll":
            if let scroll = views(window?.contentView).compactMap({ $0 as? NSScrollView }).first, let page = scroll.documentView {
                page.scrollToVisible(NSRect(x: 0, y: page.isFlipped ? page.bounds.height - 1 : 0, width: 1, height: 1))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        case "size":
            let scroll = views(window?.contentView).compactMap { $0 as? NSScrollView }.first
            print("高さ: \(Int(window?.frame.height ?? 0)) 下の端: \(Int(window?.frame.minY ?? 0)) 隠れている分: \(Int((scroll?.documentView?.frame.height ?? 0) - (scroll?.contentView.bounds.height ?? 0)))")
        case "name": name = value
        case "link":
            let image = views(window?.contentView).compactMap { ($0 as? NSImageView)?.image }.first { $0.size.width > 200 }
            let picture = image?.cgImage(forProposedRect: nil, context: nil, hints: nil).map { CIImage(cgImage: $0) }
            let reader = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
            let found = picture.flatMap { reader?.features(in: $0).first as? CIQRCodeFeature }
            print("リンク: \(found?.messageString ?? "なし")")
        case "tap":
            guard let window, let height = window.contentView?.bounds.height else { return }
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                window.sendEvent(NSEvent.mouseEvent(with: kind, location: NSPoint(x: 5, y: height - 5), modifierFlags: [], timestamp: 0,
                                                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            }
        case "type", "edit":
            let words = value.split(separator: " ", maxSplits: 1).map(String.init)
            guard let field = views(window?.contentView).compactMap({ $0 as? NSTextField })
                .first(where: { $0.isEditable && $0.accessibilityLabel() == words[0] }) else { return print("欄がない: \(value)") }
            window?.makeFirstResponder(field)
            field.currentEditor()?.string = words.count > 1 ? words[1] : ""
            if parts[0] == "type" { window?.makeFirstResponder(nil) }
        case "answer": answer = value == "yes"
        case "owner": isOwner = value == "yes"
        case "copy":
            board.clearContents()
            board.setString(value, forType: .string)
        case "paste": print("中身: \(board.string(forType: .string) ?? "")")
        case "network": network.router = value == "none" ? nil : value
        case "light", "dark": NSApp.appearance = NSAppearance(named: parts[0] == "dark" ? .darkAqua : .aqua)
        case "approval": loginItem.needsApproval = value == "on"
        case "deny": clipboard.isDenied = value == "on"
        case "reopen": _ = app.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
        case "key": // ⌘ と一緒に押したときの操作が、どこに効くか。⌘C などは本物のクリップボードを変えるので、実行しない
            let item = NSApp.mainMenu?.items.first?.submenu?.items.first { $0.keyEquivalent == value }
            let target = item?.action.flatMap(responder)
            print("キー: \(target.map { "\(type(of: $0))" } ?? "なし")")
        case "speech": // 読み上げで伝わる、ボタンの名前
            for button in views(window?.contentView).compactMap({ $0 as? NSButton }) where !button.isHiddenOrHasHiddenAncestor {
                print("読み上げ: \(button.accessibilityLabel() ?? button.title)")
            }
            print("おわり")
        case "sleep": app.engine.sleep()
        case "wake": app.engine.wake()
        case "picture":
            guard let view = window?.contentView?.superview, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: image)
            try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: value))
            print("おわり")
        default: print("知らない指示: \(line)")
        }
    }

    /// 選ばれている部品から窓まで、順にたどって、その操作を受け持つもの
    private static func responder(to action: Selector) -> NSResponder? {
        var next = window?.firstResponder
        while let one = next, !one.responds(to: action) { next = one.nextResponder }
        return next
    }

    private static func views(_ view: NSView?) -> [NSView] {
        guard let view else { return [] }
        return [view] + view.subviews.flatMap(views)
    }

    private static func describe(_ view: NSView?) {
        for view in views(view) where !view.isHiddenOrHasHiddenAncestor {
            if let button = view as? NSButton {
                print("部品: \(button.isEnabled ? "○" : "－")\(button.state == .on ? "✓" : " ") \(button.title)")
            } else if let page = view as? NSTextView {
                print("文章: \(page.string)")
            } else if let field = view as? NSTextField {
                print("文字: \(field.stringValue)")
            }
        }
    }
}

private final class TrialClipboard: Clipboard {
    private let real: SystemClipboard
    private let lock = NSLock()
    private var denied = false
    init(_ board: NSPasteboard) { real = SystemClipboard(board) }
    var isDenied: Bool {
        get { lock.withLock { denied } }
        set { lock.withLock { denied = newValue } }
    }
    var changeCount: Int { real.changeCount }
    var isConcealed: Bool { real.isConcealed }
    func read() -> Data? { isDenied ? nil : real.read() }
    func write(_ text: Data) -> Bool { real.write(text) }
}

private final class TrialNetwork: NetworkProbe {
    private let lock = NSLock()
    private var value: String? = "home"
    var router: String? {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
    func interfaces() -> [Interface] { [Interface(name: "en7", address: 0xC0A80A02, mask: 0xFFFFFF00)] }
    func router(of interface: Interface) -> Router? { router.map { Router(mac: $0, address: 0xC0A80A01) } }
    func isWiFi(_ interface: Interface) -> Bool { true }
}

private final class TrialLoginItem: LoginItem {
    var isOn = false
    var needsApproval = false
    func set(_ on: Bool) { isOn = on }
}

private final class SilentAnnouncer: Announcer {
    private final class Nothing: Announcement { func close() {} }
    func open(interface: String, port: UInt16, queue: DispatchQueue, onFailure: @escaping (Int32) -> Void) -> Announcement { Nothing() }
}
#endif
