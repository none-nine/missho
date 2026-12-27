import Foundation
import Network

/// スマホ1台との1本の接続。TLS の開始から、相手の確認、切れるまで。
/// 中の値はすべて、LinkServer と同じ1つの列（queue）の上だけで触る。
public final class PhoneConnection {
    enum Ending: Equatable {
        case phoneClosed // 画面オフのたびに切れるので、異常ではない
        case silent // 生存確認が来ない
        case cut(String) // こちらの都合で切った（入れ替え、眠る前など）
        case rejected(String) // 決まりに合わないので断った
        case broken(String) // 通信の失敗
        case registered // 登録が済んだ。スマホは、新しい鍵でつなぎ直す

        var text: String {
            switch self {
            case .phoneClosed: return "相手が切った"
            case .silent: return "生存確認が来ない"
            case .registered: return "登録が済んだ"
            case .cut(let why), .rejected(let why), .broken(let why): return why
            }
        }
    }

    /// 相手の確認で受け取った番号の先頭。記録で見分けるためのもの
    public var name: String { phone?.prefix(2).map { String(format: "%02x", $0) }.joined() ?? "?" }

    private(set) var phone: Data?
    private var confirmedAt = 0.0
    /// つながっていた時間（秒）
    var seconds: Double { ((monotonicSeconds() - confirmedAt) * 10).rounded() / 10 }
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let desk: Desk
    private let certHash: Data
    private let limits: LinkServer.Limits
    private var timer: DispatchWorkItem?
    private var ended = false

    /// 鍵と登録のことを聞く先。LinkServer が用意する
    struct Desk {
        /// 登録済みのスマホの鍵
        var key: (Data) -> LinkKey?
        /// 今使える合言葉。なければ nil
        var ticket: () -> Data?
        /// 合言葉を、この接続が使い始める。その間に作り直したか、ほかの接続が使っている途中なら false
        var claim: (Data) -> Bool
        /// スマホに渡す名前
        var macName: String
        /// 一覧に加える（番号・機種名・鍵）。書けなければ false
        var register: (Data, String, Data) -> Bool
    }

    var onConfirmed: (() -> Void)?
    /// PING 以外が届いたとき
    var onFrame: ((Kind, Data) -> LinkServer.Handling)?
    var onEnd: ((Ending) -> Void)?
    /// 切れ終わったとき（相手に知らせ終えた）。1回だけ呼ぶ
    var onClosed: (() -> Void)?

    init(_ connection: NWConnection, queue: DispatchQueue, desk: Desk, certHash: Data, limits: LinkServer.Limits) {
        self.connection = connection
        self.queue = queue
        self.desk = desk
        self.certHash = certHash
        self.limits = limits
    }

    func start() {
        // 少しずつ送り続けて居座る接続を、相手の確認が済むまでの合計の時間で打ち切る
        setTimer(limits.confirm, .broken("時間切れ"))
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready: self?.greet()
            case .failed(let error), .waiting(let error): self?.end(.broken(Self.describe(error)))
            default: break
            }
        }
        connection.start(queue: queue)
    }

    func send(_ kind: Kind, _ payload: Data = Data(), then next: (() -> Void)? = nil) {
        connection.send(content: Wire.frame(kind, payload), completion: .contentProcessed { [weak self] error in
            if let error {
                self?.end(.broken(Self.describe(error)))
            } else {
                next?()
            }
        })
    }

    func end(_ reason: Ending) {
        guard !ended else { return }
        ended = true
        timer?.cancel()
        // 切れ終わるまで、自分を残しておく
        connection.stateUpdateHandler = { [self] state in
            guard case .cancelled = state else { return }
            onClosed?()
            onClosed = nil
            connection.stateUpdateHandler = nil
        }
        connection.cancel()
        let report = onEnd
        (onConfirmed, onFrame, onEnd) = (nil, nil, nil)
        report?(reason)
    }

    // ---- 相手の確認 ----

    private func greet() {
        receive(limit: Wire.smallLimit) { [weak self] kind, data in
            guard let self else { return }
            guard kind == Kind.hello.rawValue else { return self.end(.rejected("Misshoの通信ではありません")) }
            switch Hello.read(data) {
            case .broken: self.end(.rejected("Misshoの通信ではありません"))
            case .otherVersion: self.refuse(.version, "つなぎ方の版が違います")
            case .hello(let hello): self.challenge(hello)
            }
        }
    }

    private func challenge(_ hello: Hello) {
        let ticket = hello.purpose == .register ? desk.ticket() : nil
        switch hello.purpose {
        case .link where desk.key(hello.phone) == nil: return refuse(.notRegistered, "登録されていないスマホです")
        case .register where ticket == nil: return refuse(.registrationClosed, "登録の受け付け中ではありません")
        default: break
        }
        let challenge = Data([Wire.version]) + randomBytes(Wire.nonceSize)
        send(.challenge, challenge)
        receive(limit: Wire.smallLimit) { [weak self] kind, proof in
            self?.check(kind, proof, ticket: ticket, hello: hello, challenge: challenge)
        }
    }

    private func check(_ kind: UInt8, _ proof: Data, ticket: Data?, hello: Hello, challenge: Data) {
        // 鍵は、待つ間に外されたり入れ替わったりするので、ここで取り直す
        guard let key = ticket.map(LinkKey.init) ?? desk.key(hello.phone) else {
            return refuse(.notRegistered, "登録されていないスマホです")
        }
        guard kind == Kind.proof.rawValue,
              key.isValid(proof, .phone, certHash: certHash, hello: hello.raw, challenge: challenge) else {
            return refuse(.wrongProof, "相手を確認できません（鍵の違い）")
        }
        if let ticket, !desk.claim(ticket) {
            return refuse(.registrationClosed, "登録の受け付け中ではありません")
        }
        send(.proof, key.proof(.mac, certHash: certHash, hello: hello.raw, challenge: challenge))
        if ticket != nil { return register(hello.phone) }
        phone = hello.phone
        confirmedAt = monotonicSeconds()
        onConfirmed?()
        listen()
    }

    /// 理由を送り終えてから切る。先に切ると、スマホが理由を表示できない
    private func refuse(_ reason: Refusal, _ note: String) {
        send(.refused, Data([reason.rawValue, Wire.version, Wire.version])) { [weak self] in self?.end(.rejected(note)) }
    }

    // ---- 登録 ----

    private func register(_ number: Data) {
        let key = randomBytes(Wire.keySize)
        send(.newKey, key + Wire.nameBytes(desk.macName))
        receive(limit: Wire.nameLimit) { [weak self] kind, data in
            guard let self else { return }
            guard kind == Kind.phoneName.rawValue, let name = Wire.name(data) else {
                return self.end(.rejected("登録の途中で、決まりに合わないデータが来ました"))
            }
            guard self.desk.register(number, name, key) else { return self.refuse(.cannotSave, "スマホの登録を保存できません") }
            self.send(.registered) { [weak self] in self?.end(.registered) }
        }
    }

    // ---- 確認のあと ----

    /// 次の1つを待つ。スマホは30秒ごとに生存確認を送るので、しばらく何も来なければ切れている
    private func listen() {
        guard !ended else { return }
        setTimer(limits.idle, .silent)
        receive(limit: Wire.copyHead + Wire.copyLimit) { [weak self] number, payload in
            guard let self else { return }
            let kind = Kind(rawValue: number)
            if kind == .ping {
                // 返事を送れてから次を読む。相手が返事を読まずに送り続けても、返事をため込まない
                self.send(.pong) { [weak self] in self?.listen() }
                return
            }
            switch kind.flatMap({ self.onFrame?($0, payload) }) ?? .refused("知らない種類のデータです") {
            case .done: self.listen()
            case .refused(let reason): self.end(.rejected(reason))
            }
        }
    }

    /// 1つ受け取る。長さは、中身を受け取る前に確かめる
    private func receive(limit: Int, _ done: @escaping (UInt8, Data) -> Void) {
        read(Wire.headSize) { [weak self] head in
            let (size, kind) = Wire.readHead(head)
            guard size <= limit else {
                self?.end(.rejected("大きすぎるデータです"))
                return
            }
            self?.read(size) { done(kind, $0) }
        }
    }

    private func read(_ size: Int, _ done: @escaping (Data) -> Void) {
        guard size > 0 else { return done(Data()) }
        connection.receive(minimumIncompleteLength: size, maximumLength: size) { [weak self] data, _, _, error in
            guard let self, !self.ended else { return }
            if let data, data.count == size {
                done(data)
            } else if let error {
                self.end(.broken(Self.describe(error)))
            } else {
                self.end(.phoneClosed)
            }
        }
    }

    private func setTimer(_ seconds: TimeInterval, _ reason: Ending) {
        timer?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.end(reason) }
        timer = item
        queue.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    /// 種類だけを返す。説明文には IP が入ることがあるので使わない
    private static func describe(_ error: NWError) -> String {
        switch error {
        case .posix(let code): return said("通信 %d", Int(code.rawValue))
        case .tls(let status): return "TLS \(status)"
        case .dns(let code): return "DNS \(code)"
        default: return "不明"
        }
    }
}
