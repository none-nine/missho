import CryptoKit
import Foundation
import Network

/// Missho:M の、画面を持たない部分のすべて。アプリはこれだけを使う。
/// 知らせ（onStatus など）は、メインの列で呼ぶ。ほかの呼び出しは、どの列からでもよい。
public final class Receiver {
    public struct Files {
        public let vault: Vault
        /// 前の版の証明書とルーターの記録。初めて動くときに引き継ぐ（消さない）
        public var oldCertificate: URL?
        public var oldHome: URL?

        /// folder の中に、まとめて置く。isSealed: 暗号にするか（試験では、中身を見られるようにオフにする）
        public init(folder: URL, isSealed: Bool = true) { vault = Vault(folder: folder, isSealed: isSealed) }

        /// 証明書。なければ、前の版のものを引き継ぐか、作る（作り直すと、スマホの登録がやり直しになる）
        func certificate() throws -> Certificate {
            let file = vault.file(.certificate)
            do {
                if let pem = try file.read() { return try Certificate(pem: pem) }
            } catch is CryptoKitError { // 暗号を開けない
                throw Certificate.Problem.broken
            } catch Certificate.Problem.unreadable {
                throw Certificate.Problem.broken
            }
            let old = oldCertificate.flatMap { try? Data(contentsOf: $0) }.flatMap { (try? Certificate(pem: $0)) == nil ? nil : $0 } // 壊れていれば使わない
            let pem = try old ?? Certificate.make()
            let certificate = try Certificate(pem: pem)
            try file.write(pem)
            return certificate
        }

        /// 壊れた証明書をよけて（消さない）、新しく作る。登録済みのスマホは、QR コードを読み取り直すまでつながらない
        public func remakeCertificate() throws {
            let pem = try Certificate.make()
            _ = try Certificate(pem: pem) // 使えると確かめてから入れ替える
            let file = vault.file(.certificate)
            file.setAside()
            try file.write(pem)
        }
    }

    /// 登録できる数
    public static let phonesLimit = 10
    public static let networksLimit = 20
    /// 名前の長さ（文字）
    public static let nameLimit = 40

    /// 普段はどれも変えない。試験で短くするためのもの
    public struct Options {
        public var port = Wire.port
        public var host: IPv4Address? // 決めると、その IP だけで待つ
        public var link = LinkServer.Limits()
        public var copy = CopyExchange.Limits()
        public var settle = 0.5
        public var clipboardInterval = 0.5
        public var networkInterval = 10.0
        public var sleepLimit = 60.0
        /// 1つの相手から、1分間に受け付ける回数
        public var rate = 30
        /// QR コードの合言葉が使える時間（秒）
        public var registration = 180.0
        /// 決めると、QR コードにこの接続先を入れる（仮想スマホからは、Mac が別の IP で見えるため）
        public var linkHost: String?
        public init() {}
    }

    /// macOS とのつなぎ目。試験では代わりのものに替える
    public struct Parts {
        public var clipboard: Clipboard = SystemClipboard()
        public var network: NetworkProbe = SystemNetwork()
        public var announcer: Announcer = SystemAnnouncer()
        public var macName: () -> String = { Host.current().localizedName ?? "Mac" }
        public var isDisplayAsleep: () -> Bool = MisshoCore.isDisplayAsleep
        public var now: () -> Double = monotonicSeconds
        public init() {}
    }

    public var onStatus: (HomeNetwork.Status) -> Void = { _ in }
    /// 今いる場所（わからなければ nil）と、信頼するネットワークの一覧。変わったとき
    public var onNetworks: (CurrentNetwork?, [TrustedNetwork]) -> Void = { _, _ in }
    /// つながっているスマホの数
    public var onPhones: (Int) -> Void = { _ in }
    /// コピーを受け取った・渡したとき。値は文字数
    public var onReceived: (Int) -> Void = { _ in }
    public var onSent: (Int) -> Void = { _ in }
    /// クリップボードの読み取りが、macOS の設定で拒否された（true）・許可されたとき
    public var onClipboardDenied: (Bool) -> Void = { _ in }
    /// 待ち受けが始まったとき、だめだったとき
    public var onListening: (LinkServer.Listening) -> Void = { _ in }

    /// 登録済みのスマホ。動き始めたときと、変わったとき
    public var onBook: ([RegisteredPhone]) -> Void = { _ in }
    /// スマホを1台登録したとき
    public var onRegistered: (RegisteredPhone) -> Void = { _ in }
    /// QR コードの時間切れ
    public var onRegistrationExpired: () -> Void = {}

    private let queue: DispatchQueue
    private let options: Options
    private let parts: Parts
    private let journal: Journal
    private let server: LinkServer
    private let copies: CopyClock
    private let exchange: CopyExchange
    private let home: HomeNetwork
    private let book: PhoneBook
    private var port: UInt16? // 待ち受けている番号
    private let beacon: Beacon
    private var sleepGuard: SleepGuard
    private var rate: RateLimiter
    private var status: HomeNetwork.Status?
    private var toldNetworks: (here: CurrentNetwork?, all: [TrustedNetwork])?
    private var listening = false
    private var timer: DispatchSourceTimer?

    public init(files: Files, journal: Journal, rules: Rules = Rules(), options: Options = Options(), parts: Parts = Parts()) throws {
        queue = DispatchQueue(label: "local.missho.link")
        (self.options, self.parts, self.journal) = (options, parts, journal)
        book = PhoneBook(file: files.vault.file(.phones), log: journal.log)
        server = LinkServer(certificate: try files.certificate(), book: book,
                            macName: parts.macName(), limits: options.link, queue: queue)
        copies = CopyClock(clipboard: parts.clipboard, settle: options.settle, now: parts.now)
        exchange = CopyExchange(server: server, copies: copies, rules: rules, limits: options.copy, now: parts.now)
        home = HomeNetwork(probe: parts.network, file: files.vault.file(.networks), old: files.oldHome,
                           keep: options.networkInterval, log: journal.log)
        beacon = Beacon(announcer: parts.announcer, port: options.port, queue: queue)
        sleepGuard = SleepGuard(limit: options.sleepLimit, isDisplayAsleep: parts.isDisplayAsleep, now: uptimeSeconds)
        rate = RateLimiter(limit: options.rate)

        server.log = journal.log
        server.debug = { journal.debug($0, $1, text: $2) }
        copies.debug = { journal.debug($0, $1) }
        copies.onDenied = { [weak self] denied in
            journal.log(denied ? said("クリップボードの読み取りが許可されていません") : said("クリップボードの読み取りが許可されました"))
            DispatchQueue.main.async { self?.onClipboardDenied(denied) }
        }
        beacon.log = journal.log
        beacon.onChange = { journal.debug("beacon", ["shown": $0]) }
        exchange.onReceived = { [weak self] count in DispatchQueue.main.async { self?.onReceived(count) } }
        exchange.onSent = { [weak self] count in DispatchQueue.main.async { self?.onSent(count) } }
        server.admit = { [weak self] in self?.admit($0) ?? .refuseQuietly }
        server.onPhones = { [weak self] count in DispatchQueue.main.async { self?.onPhones(count) } }
        server.onRegistered = { [weak self] phone in
            guard let self else { return }
            self.tellBook()
            DispatchQueue.main.async { self.onRegistered(phone) }
        }
        server.onRegistrationExpired = { [weak self] in DispatchQueue.main.async { self?.onRegistrationExpired() } }
        server.onListening = { [weak self] result in
            guard let self else { return }
            if case .ready(let port) = result { self.port = port } else { self.port = nil }
            self.listening = self.port != nil
            switch result {
            case .ready: journal.log(said("待ち受けを始めました"))
            case .portInUse: journal.log(said("待ち受けできません(%d番は、ほかのプログラムが使用中)", Int(options.port)))
            case .failed: journal.log(said("待ち受けできません"))
            }
            self.look()
            DispatchQueue.main.async { self.onListening(result) }
        }
    }

    public func start() throws {
        queue.async { [weak self] in self?.tellBook() }
        try server.start(port: options.port, host: options.host)
        copies.start(interval: options.clipboardInterval)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: options.networkInterval,
                       leeway: .milliseconds(Int(options.networkInterval * 100)))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            home.update()
            look()
            copies.queue.async { [copies] in copies.checkAccess() }
        }
        timer.resume()
        self.timer = timer
    }

    /// 切って、待ち受けと名前の公開をやめる。もう一度始めるときは作り直す
    public func stop() {
        queue.sync {
            timer?.cancel()
            server.closeRegistration()
            beacon.show(on: [])
            server.stop()
        }
        copies.queue.async { [copies] in copies.stop() }
        server.waitUntilClosed(timeout: 1)
    }

    // ---- 眠り ----

    /// 眠る直前に呼ぶ。切らないと、スマホは切れたことに約1分気づかない。
    /// 切れたことがスマホに伝わるよう、少しだけ（長くて1秒）待ってから戻る
    public func sleep() {
        queue.sync {
            sleepGuard.sleep() // すぐつなぎ直してくるのを断る
            beacon.show(on: [])
            journal.debug("sleep", ["cut": server.phoneCount])
            if server.phoneCount > 0 { journal.log(said("Macが眠るので、スマホとの接続を切りました")) }
            server.cutAll("Macが眠る")
        }
        server.waitUntilClosed(timeout: 1)
    }

    public func wake() {
        queue.async { [self] in
            sleepGuard.wake()
            journal.debug("wake")
            home.update()
            look()
        }
    }

    // ---- スマホの登録 ----

    private func tellBook() {
        let phones = book.phones
        DispatchQueue.main.async { [self] in onBook(phones) }
    }

    /// 登録の受け付けを始め、QR コードに入れるリンクを渡す。信頼するネットワークにいなければ nil
    public func openRegistration(_ done: @escaping (String?) -> Void) {
        queue.async { [self] in
            let hosts = options.linkHost.map { [$0] } ?? home.homeAddresses
            var link: String?
            if let port, !hosts.isEmpty {
                link = server.openRegistration(for: options.registration)
                    .link(hosts: hosts, port: port, certHash: server.certificate.hash)
            }
            DispatchQueue.main.async { done(link) }
        }
    }

    public func closeRegistration() { queue.async { [server] in server.closeRegistration() } }

    /// 1台だけ登録を外す。書けなければ false
    public func removePhone(_ number: Data, _ done: @escaping (Bool) -> Void) {
        queue.async { [self] in
            let removed = (try? server.removePhone(number)) != nil
            if removed { journal.log(said("スマホの登録を解除しました")) }
            tellBook()
            DispatchQueue.main.async { done(removed) }
        }
    }

    /// 有効時間と最大サイズを変える
    public func setRules(_ rules: Rules) { queue.async { [exchange] in exchange.setRules(rules) } }

    // ---- 自宅 ----

    /// 今の状態を見て、変わっていれば知らせる。名前の公開もそろえる
    private func look() {
        let asleep = sleepGuard.isAsleep()
        beacon.show(on: asleep || !listening ? [] : home.homeInterfaces)
        let here = home.current, networks = home.networks
        if toldNetworks == nil || toldNetworks!.here != here || toldNetworks!.all != networks {
            toldNetworks = (here, networks)
            DispatchQueue.main.async { [self] in onNetworks(here, networks) }
        }
        let current = home.status
        // 眠りの前後は、ネットワークが切れているのがふつう。記録を増やさない
        if current == status || (asleep && current == .unknown) { return }
        status = current
        journal.log(current.message)
        DispatchQueue.main.async { [self] in onStatus(current) }
    }

    private func admit(_ entry: LinkServer.Entry) -> LinkServer.Admission {
        if sleepGuard.isAsleep() {
            journal.debug("refused_asleep")
            return .refuseQuietly
        }
        let admission = home.admission(entry)
        if home.status != status { look() } // 調べ直して変わっていたら、表示と名前の公開もすぐそろえる
        if case .refuse(let kind, let reason) = admission { return .refuse(kind: kind, reason: reason) }
        guard rate.allow(entry.client.number, at: parts.now()) else {
            return .refuse(kind: "rate", reason: said("回数の上限を超えたので拒否しました: %@", "\(entry.client)"))
        }
        return .allow
    }

    public enum NetworkProblem { case noRouter, cannotSave, full }

    /// 今いる場所を、信頼するネットワークに加える。うまくいけば nil。
    /// expected は、利用者に見せた CurrentNetwork の router。確かめる間に場所が変わっていたら noRouter
    public func addNetwork(name: String, expected: String?, _ done: @escaping (NetworkProblem?) -> Void) {
        queue.async { [self] in
            let problem: NetworkProblem?
            do {
                problem = try home.addCurrent(name: name, expected: expected) ? nil : .noRouter
            } catch is HomeNetwork.Full {
                problem = .full
            } catch {
                problem = .cannotSave
            }
            look()
            DispatchQueue.main.async { done(problem) }
        }
    }

    /// 1つだけ登録を外す。書けなければ false
    public func removeNetwork(_ router: String, _ done: @escaping (Bool) -> Void) {
        queue.async { [self] in
            let removed = (try? home.remove(router)) != nil
            // どのネットワークから来た接続かは覚えていないので、全部切る。ほかの場所のものは、すぐつなぎ直してくる
            if removed { server.cutAll("ネットワークの登録を解除") }
            if home.homeAddresses.isEmpty { server.closeRegistration() }
            look()
            DispatchQueue.main.async { done(removed) }
        }
    }

    // ---- コピー ----

    /// メニューの「送る」。うまくいけば nil
    public func sendNow(_ done: @escaping (CopyExchange.Problem?) -> Void) {
        exchange.sendNow { problem in DispatchQueue.main.async { done(problem) } }
    }

    /// ここまでに頼んだことが、2つの列を往復して済んだあとに呼ぶ（試験用）
    public func whenSettled(_ done: @escaping () -> Void) {
        queue.async { [queue, copies] in
            copies.queue.async { queue.async { copies.queue.async { queue.async(execute: done) } } }
        }
    }

    /// 自動で送るか
    public func setAutosend(_ on: Bool) {
        copies.queue.async { [copies] in copies.autosend = on }
    }
}
