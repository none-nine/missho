import Foundation
import Network

/// スマホの入口。TLS 1.3 だけで待ち受け、相手の確認が済んだスマホを覚えておく。
/// 中の値はすべて queue の上だけで触る。
public final class LinkServer {
    /// 待ち受けの結果
    public enum Listening {
        case ready(UInt16)
        case portInUse // 番号を、ほかのプログラムが使っている
        case failed
    }

    public struct Limits {
        /// つながってから、相手の確認が済むまでの時間（秒）
        public var confirm: TimeInterval = 15
        /// 何も届かないまま待つ時間（秒）。スマホは30秒ごとに生存確認を送る
        public var idle: TimeInterval = 120
        public init() {}
    }

    /// つないできた相手と、受けた Mac 側の IP
    public struct Entry {
        public let client: IPv4Address
        public let local: IPv4Address
    }

    public enum Admission {
        case allow
        /// 理由を記録に残して断る。kind は、同じ種類の記録をまとめるための名前
        case refuse(kind: String, reason: String)
        /// 何も記録せずに断る
        case refuseQuietly
    }

    enum Handling {
        case done
        /// 決まりに合わないので切る
        case refused(String)
    }

    /// 暗号の通信を始める前に、受け付けてよいかを決める。何も決めなければ、全部断る
    public var admit: (Entry) -> Admission = { _ in .refuseQuietly }
    public var log: (String) -> Void = { _ in }
    /// 開発の間の詳しい記録（出来事、値、コピーの中身）
    var debug: (String, [String: Any], Data?) -> Void = { _, _, _ in }
    /// 相手の確認が済んだスマホの数が変わったとき
    var onPhones: (Int) -> Void = { _ in }
    var phoneCount: Int { active.count }
    public var onConnected: (PhoneConnection) -> Void = { _ in }
    public var onDisconnected: (PhoneConnection) -> Void = { _ in }
    /// 生存確認以外が届いたとき
    var onFrame: (PhoneConnection, Kind, Data) -> Handling = { _, _, _ in .refused("知らない種類のデータです") }
    /// 待ち受けが始まったら番号、だめなら nil
    public var onListening: (Listening) -> Void = { _ in }

    let queue: DispatchQueue
    let certificate: Certificate
    private let book: PhoneBook
    private let macName: String
    private var ticket: Ticket?
    /// スマホが一覧に加わったとき
    var onRegistered: (RegisteredPhone) -> Void = { _ in }
    /// 登録の受け付けが、時間切れで終わったとき
    var onRegistrationExpired: () -> Void = {}
    private let limits: Limits
    private var listener: NWListener?
    private var open: [ObjectIdentifier: PhoneConnection] = [:]
    /// スマホの番号 → 相手の確認が済んだ接続（1台につき最大1本）
    private var active: [Data: PhoneConnection] = [:]
    private let closing = DispatchGroup() // 切れ終わっていない接続
    private var noted: [String: ContinuousClock.Instant] = [:]

    init(certificate: Certificate, book: PhoneBook, macName: String, limits: Limits = Limits(), queue: DispatchQueue) {
        self.certificate = certificate
        self.book = book
        self.macName = macName
        self.limits = limits
        self.queue = queue
    }

    /// 待ち受けを始める。host を渡すと、その IP だけで待つ（試験で 127.0.0.1 に絞るため）
    public func start(port: UInt16 = Wire.port, host: IPv4Address? = nil) throws {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv13)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv13)
        sec_protocol_options_set_local_identity(options, certificate.identity)
        // 前の接続の続きから始める機能は使わない。毎回、証明書から確かめる
        sec_protocol_options_set_tls_tickets_enabled(options, false)
        sec_protocol_options_set_tls_resumption_enabled(options, false)

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.allowLocalEndpointReuse = true
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        guard let number = NWEndpoint.Port(rawValue: port) else { throw NWError.posix(.EINVAL) }
        if let host {
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(host), port: number)
        }
        let listener = host == nil ? try NWListener(using: parameters, on: number) : try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            switch state {
            case .ready: self?.onListening((listener?.port?.rawValue).map { .ready($0) } ?? .failed)
            case .failed(.posix(.EADDRINUSE)): self?.onListening(.portInUse)
            case .failed: self?.onListening(.failed)
            default: break
            }
        }
        self.listener = listener
        listener.start(queue: queue)
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        cutAll("終了")
    }

    /// つながっているスマホを全部切る
    public func cutAll(_ reason: String) {
        open.values.forEach { $0.end(.cut(reason)) }
    }

    /// 切ったことが相手に伝わるまで待つ。queue の外から呼ぶ
    func waitUntilClosed(timeout: TimeInterval) {
        _ = closing.wait(timeout: .now() + timeout)
    }

    // ---- スマホの登録 ----

    /// 登録の受け付けを始める。前の合言葉は使えなくなる
    func openRegistration(for lifetime: TimeInterval) -> Ticket {
        let new = Ticket(lifetime: lifetime)
        ticket = new
        queue.asyncAfter(deadline: .now() + lifetime) { [weak self] in
            guard let self, self.ticket?.secret == new.secret else { return } // もう使われたか、やめた
            self.ticket = nil
            self.log(said("スマホの登録を時間切れで終えました"))
            self.onRegistrationExpired()
        }
        return new
    }

    func closeRegistration() { ticket = nil }

    /// 登録を外し、つながっていれば切る
    func removePhone(_ number: Data) throws {
        try book.remove(number)
        active[number]?.end(.cut("スマホの登録を解除"))
    }

    private func desk(for id: @escaping () -> ObjectIdentifier?) -> PhoneConnection.Desk {
        .init(key: { [book] in book.key(for: $0) },
              ticket: { [weak self] in
                  guard let ticket = self?.ticket, ticket.isValid, ticket.user == nil else { return nil }
                  return ticket.secret
              },
              claim: { [weak self] secret in
                  guard let ticket = self?.ticket, ticket.secret == secret, ticket.isValid, ticket.user == nil else { return false }
                  self?.ticket?.user = id()
                  return true
              },
              macName: macName,
              register: { [weak self] in self?.register($0, name: $1, key: $2, by: id()) ?? false })
    }

    private func register(_ number: Data, name: String, key: Data, by id: ObjectIdentifier?) -> Bool {
        guard ticket != nil, ticket?.user == id else { return false } // その間にやめたか、作り直した
        do {
            try book.add(number, name: name, key: key)
        } catch {
            return false
        }
        ticket = nil
        active[number]?.end(.cut("スマホを登録し直した")) // 前の鍵の接続
        log(said("スマホを登録しました"))
        if let phone = book.phones.first(where: { $0.number == number }) { onRegistered(phone) }
        return true
    }

    // ---- 受付 ----

    private func accept(_ connection: NWConnection) {
        // start の前なので、暗号の通信はまだ始まっていない
        guard case .hostPort(.ipv4(let client), _) = connection.endpoint,
              case .hostPort(.ipv4(let local), _)? = connection.currentPath?.localEndpoint else {
            note("address", said("相手のアドレスがわからないので拒否しました"))
            return connection.cancel()
        }
        switch admit(Entry(client: client, local: local)) {
        case .allow: break
        case .refuse(let kind, let reason):
            note(kind, reason)
            return connection.cancel()
        case .refuseQuietly:
            return connection.cancel()
        }

        weak var made: PhoneConnection?
        let phone = PhoneConnection(connection, queue: queue, desk: desk { made.map(ObjectIdentifier.init) },
                                    certHash: certificate.hash, limits: limits)
        made = phone
        let id = ObjectIdentifier(phone)
        open[id] = phone
        closing.enter()
        phone.onClosed = { [closing] in closing.leave() }
        phone.onConfirmed = { [weak self, unowned phone] in self?.confirmed(phone) }
        phone.onFrame = { [weak self, unowned phone] in self?.onFrame(phone, $0, $1) ?? .refused("終了") }
        phone.onEnd = { [weak self, unowned phone] in self?.ended(phone, $0) }
        phone.start()
    }

    private func confirmed(_ phone: PhoneConnection) {
        guard let number = phone.phone else { return }
        // 同じスマホなら、新しいほうが正しい（古いほうは、切れたことにまだ気づいていないだけ）。
        // 別のスマホの接続は切らない（切ると、つなぎ直して奪い合いになる）
        let old = active.updateValue(phone, forKey: number)
        old?.end(.cut("新しい接続に入れ替え"))
        log(said("スマホがつながりました"))
        debug("connected", ["phone": phone.name, "replaced": old != nil], nil)
        onPhones(active.count)
        onConnected(phone)
    }

    private func ended(_ phone: PhoneConnection, _ reason: PhoneConnection.Ending) {
        let id = ObjectIdentifier(phone)
        open[id] = nil
        if ticket?.user == id { ticket?.user = nil } // 登録の途中で切れた。もう一度写せば続けられる
        if let number = phone.phone {
            if active[number] === phone { active[number] = nil } // 入れ替わったあとなら、新しいほうを消さない
            log(said("スマホとの接続が切れました"))
            debug("disconnected", ["phone": phone.name, "why": reason.text, "seconds": phone.seconds], nil)
            onDisconnected(phone)
            onPhones(active.count)
        }
        switch reason {
        case .rejected(let why): note("link", said("接続を断りました: %@", said(why)))
        case .broken(let why) where phone.phone == nil: note("link-error", said("接続が途中で切れました: %@", said(why)))
        case .phoneClosed where phone.phone == nil: note("link-error", said("接続が途中で切れました"))
        default: break
        }
    }

    /// 断った記録は種類ごとに1分1回まで。大量に来ても記録を膨らませない
    private func note(_ kind: String, _ message: String) {
        let now = ContinuousClock.now // 寝ていた時間も数える時計
        if let last = noted[kind], now - last < .seconds(60) { return }
        noted[kind] = now
        log(message)
    }
}
