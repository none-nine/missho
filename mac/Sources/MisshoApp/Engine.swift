import Foundation
import MisshoCore

/// 受信を動かし、画面に見せる状態を持つ。メインの列だけで使う
final class Engine {
    enum State: Equatable {
        case stopped // 利用者が止めた
        case starting
        // 待ち受けできない。しばらくして、また試す
        case failed
        case portInUse // 番号を、ほかのプログラムが使っている
        case badCertificate // 証明書のファイルが壊れている。作り直すまで直らないので、くり返し試さない
        case running
    }

    struct Last {
        let date: Date
        let length: Int
    }

    private(set) var state = State.stopped { didSet { onChange() } }
    private(set) var home: HomeNetwork.Status? { didSet { onChange() } }
    /// 登録済みのスマホ。まだわからない間は nil
    private(set) var registered: [RegisteredPhone]? { didSet { onChange() } }
    private(set) var phones = 0 { didSet { onChange() } }
    /// 今いる場所。わからなければ nil
    private(set) var here: CurrentNetwork? { didSet { onChange() } }
    private(set) var networks: [TrustedNetwork] = [] { didSet { onChange() } }
    /// クリップボードの読み取りを、macOS の設定で拒否されている
    private(set) var isClipboardDenied = false { didSet { onChange() } }
    var onChange: () -> Void = {}
    /// スマホを1台登録したとき（機種名）と、QR コードの時間切れ
    var onRegistered: (String) -> Void = { _ in }
    var onRegistrationExpired: () -> Void = {}

    let place: Place
    private let journal: Journal
    private var receiver: Receiver?
    private let protection: Protection
    private var isConfirming = false

    init(place: Place) {
        self.place = place
        journal = Journal(file: place.log, detail: place.detail, detailSwitch: place.detailSwitch)
        protection = Protection(file: place.files.vault.file(.protection))
        place.files.vault.notes.forEach(journal.log)
        place.defaults.register(defaults: ["autosend": true, "lifetimeMinutes": 2, "maxKilobytes": 1000, "port": Int(place.options.port)])
    }

    // ---- 動かす・止める ----

    func start() {
        guard receiver == nil else { return }
        state = .starting
        do {
            var options = place.options
            options.port = UInt16(exactly: port) ?? options.port
            let receiver = try Receiver(files: place.files, journal: journal, rules: rules, options: options, parts: place.parts)
            // 止めたあとに、前の受信の知らせが遅れて来ることがあるので、今のものかを確かめる
            func current(_ work: @escaping (Engine) -> Void) {
                if let self = weakSelf.value, self.receiver === weakReceiver.value { work(self) }
            }
            let weakSelf = Weak(self), weakReceiver = Weak(receiver)
            receiver.onListening = { result in
                current {
                    switch result {
                    case .ready: $0.state = .running
                    case .portInUse: $0.retryLater(.portInUse)
                    case .failed: $0.retryLater(.failed)
                    }
                }
            }
            receiver.onStatus = { status in current { $0.home = status } }
            receiver.onBook = { phones in current { $0.registered = phones } }
            receiver.onNetworks = { here, all in current { ($0.networks, $0.here) = (all, here) } }
            receiver.onRegistered = { phone in current { $0.onRegistered(phone.name) } }
            receiver.onRegistrationExpired = { current { $0.onRegistrationExpired() } }
            receiver.onClipboardDenied = { denied in current { $0.isClipboardDenied = denied } }
            receiver.onPhones = { count in current { $0.phones = count } }
            receiver.onReceived = { length in current { $0.remember("lastReceived", length) } }
            receiver.onSent = { length in current { $0.remember("lastSent", length) } }
            receiver.setAutosend(autosend)
            self.receiver = receiver
            try receiver.start()
        } catch Certificate.Problem.broken {
            journal.log(said("証明書のファイルが壊れているので、受信を始められません"))
            stop()
            state = .badCertificate
        } catch {
            journal.log(said("受信を用意できません: %@", "\(type(of: error))"))
            retryLater(.failed)
        }
    }

    /// 壊れた証明書を作り直して、受信を始める。できなければ false
    func remakeCertificate() -> Bool {
        guard state == .badCertificate else { return true } // 聞いている間に止められたときなど
        do {
            try place.files.remakeCertificate()
        } catch {
            journal.log(said("証明書を作り直せません: %@", "\(type(of: error))"))
            return false
        }
        journal.log(said("証明書を作り直しました"))
        start()
        return true
    }

    func stop() {
        let old = receiver
        receiver = nil
        old?.stop()
        (home, here, phones, isClipboardDenied) = (nil, nil, 0, false)
        state = .stopped
    }

    private func retryLater(_ reason: State) {
        stop()
        state = reason
        DispatchQueue.main.asyncAfter(deadline: .now() + place.options.networkInterval) { [weak self] in
            if self?.state == reason { self?.start() } // その間に止められていなければ
        }
    }

    func sleep() { receiver?.sleep() }
    func wake() { receiver?.wake() }

    // ---- コピー ----

    var autosend: Bool {
        get { place.defaults.bool(forKey: "autosend") }
        set {
            place.defaults.set(newValue, forKey: "autosend")
            receiver?.setAutosend(newValue)
            onChange()
        }
    }

    func sendNow(_ done: @escaping (CopyExchange.Problem?) -> Void) { receiver?.sendNow(done) }

    var lastReceived: Last? { last("lastReceived") }
    var lastSent: Last? { last("lastSent") }

    private func remember(_ key: String, _ length: Int) {
        place.defaults.set(["date": Date(), "length": length] as [String: Any], forKey: key)
        onChange()
    }

    private func last(_ key: String) -> Last? {
        guard let saved = place.defaults.dictionary(forKey: key), let date = saved["date"] as? Date,
              let length = saved["length"] as? Int else { return nil }
        return Last(date: date, length: length)
    }

    // ---- 登録 ----

    /// QR コードが使える時間（秒）
    var registrationTime: Double { place.options.registration }

    /// 登録の受け付けを始め、QR コードに入れるリンクを渡す。できなければ nil
    func openRegistration(_ done: @escaping (String?) -> Void) {
        guard let receiver else { return done(nil) }
        receiver.openRegistration(done)
    }

    func closeRegistration() { receiver?.closeRegistration() }
    func removePhone(_ phone: RegisteredPhone, _ done: @escaping (Bool) -> Void) { receiver?.removePhone(phone.number, done) }

    /// expected は、利用者に見せた場所。確かめる間に移っていたら、加えない
    func addNetwork(name: String, expected: CurrentNetwork, _ done: @escaping (Receiver.NetworkProblem?) -> Void) {
        receiver?.addNetwork(name: name, expected: expected.router, done)
    }

    func removeNetwork(_ network: TrustedNetwork, _ done: @escaping (Bool) -> Void) {
        receiver?.removeNetwork(network.router, done)
    }

    // ---- 重要な編集の保護 ----

    var isProtected: Bool { protection.isOn }

    /// 重要な編集の直前に、本人かを確かめる。だめなら何もせず、表示を元に戻す。
    /// 保護がオンかどうかは、画面ではなく、保存してある値で決める
    func guarded(_ reason: String, _ work: @escaping () -> Void) {
        guard protection.isOn else { return work() }
        guard !isConfirming else { return onChange() } // 確認の窓は1つだけ
        isConfirming = true
        place.confirm(text(reason)) { [weak self] isOwner in
            self?.isConfirming = false
            if isOwner { work() }
            self?.onChange()
        }
    }

    /// オフにするときだけ、本人かを確かめる（オンにするときは、今がオフなので聞かない）。
    func setProtected(_ on: Bool) {
        guarded("settings.protect.off") { [protection] in
            do { try protection.set(on) } catch { Dialog.tell(text("settings.protect.unsaved")) }
        }
        onChange()
    }

    // ---- 変えられる設定 ----

    /// 分。0 は無制限
    static let minutesRange = 0...1440
    static let kilobytesRange = 100...1000
    static let portRange = 1024...65535

    var minutes: Int {
        get { place.defaults.integer(forKey: "lifetimeMinutes") }
        set { change("lifetimeMinutes", newValue) }
    }

    var kilobytes: Int {
        get { place.defaults.integer(forKey: "maxKilobytes") }
        set { change("maxKilobytes", newValue) }
    }

    private var rules: Rules { Rules(lifetime: Double(minutes) * 60, maxBytes: kilobytes * 1000) }

    private func change(_ key: String, _ value: Int) {
        place.defaults.set(value, forKey: key)
        receiver?.setRules(rules)
        onChange()
    }

    var defaultPort: Int { Int(place.options.port) }

    /// 変えると、待ち受けを始め直す
    var port: Int {
        get { place.defaults.integer(forKey: "port") }
        set {
            place.defaults.set(newValue, forKey: "port")
            if state == .stopped { return onChange() }
            stop()
            start()
        }
    }
}

private final class Weak<Value: AnyObject> {
    weak var value: Value?
    init(_ value: Value) { self.value = value }
}
