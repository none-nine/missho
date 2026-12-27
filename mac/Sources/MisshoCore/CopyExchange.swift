import Foundation

/// つながっているスマホと、両方向のコピーをやりとりする。
/// 中の値はすべて LinkServer の列の上だけで触り、クリップボードのことは CopyClock の列に頼む。
public final class CopyExchange {
    public struct Limits {
        /// スマホへ渡したコピーの返事を待つ時間（秒）
        public var answer: TimeInterval = 10
        /// 返事のないコピーを渡し直す回数
        public var tries = 3
        public init() {}
    }

    /// 「送る」がうまくいかなかった理由。画面の文は、アプリの言語ファイルに置く
    public enum Problem: Equatable {
        case concealed, unreadable, empty, tooLarge(Int)
        /// スマホがつながっていない。このあとつながれば届く
        case noPhone
        case phoneIsNewer, phoneFailed, noAnswer
    }

    /// スマホ1台に、どのコピーまで渡したか。つなぎ直しても覚えておく
    private struct Delivery {
        var done: Int?
        var trying: Int?
        var tries = 0

        /// 渡し始める。返事のないまま何度も試したものなら、あきらめて false を返す
        mutating func start(_ version: Int, limit: Int) -> Bool {
            tries = trying == version ? tries + 1 : 1
            trying = version
            if tries > limit { done = version }
            return tries <= limit
        }
    }

    /// 返事を待っているコピー
    private struct Waiting {
        let number: UInt32 // 通信の番号
        let version: Int
        let length: Int
        let manual: Bool
        let timeout: DispatchWorkItem
    }

    private final class Session {
        let connection: PhoneConnection
        let phone: Data
        var isReady = false // REQUEST が来るまでは何も渡さない
        var number: UInt32 = 0
        var waiting: Waiting?
        var asking = false // CopyClock に聞いている途中
        var askAgain = false
        var noted: String? // 最後に詳しい記録へ残した、渡さない理由
        var sentAt = 0.0

        init(_ connection: PhoneConnection, phone: Data) {
            (self.connection, self.phone) = (connection, phone)
        }
    }

    private let server: LinkServer
    private let copies: CopyClock
    private let limits: Limits
    private let now: () -> Double
    private var rules: Rules
    private var sessions: [ObjectIdentifier: Session] = [:]
    private var deliveries: [Data: Delivery] = [:]
    /// コピーを受け取った・渡したとき。値は文字数
    var onReceived: (Int) -> Void = { _ in }
    var onSent: (Int) -> Void = { _ in }
    /// メニューの「送る」の返事を待っている人
    private var senders: [(version: Int, done: (Problem?) -> Void)] = []

    public init(server: LinkServer, copies: CopyClock, rules: Rules = Rules(), limits: Limits = Limits(),
                now: @escaping () -> Double = monotonicSeconds) {
        (self.server, self.copies, self.rules, self.limits, self.now) = (server, copies, rules, limits, now)
        copies.maxBytes = rules.maxBytes // まだ動き始めていない
        server.onConnected = { [weak self] connection in
            guard let phone = connection.phone else { return }
            guard let self else { return }
            self.sessions[ObjectIdentifier(connection)] = Session(connection, phone: phone)
            connection.send(.rules, self.rules.message) // コピーのやりとりより先に伝える
        }
        server.onDisconnected = { [weak self] connection in
            self?.sessions.removeValue(forKey: ObjectIdentifier(connection))?.waiting?.timeout.cancel()
        }
        server.onFrame = { [weak self] in self?.receive($0, $1, $2) ?? .refused("終了") }
        copies.onChange = { [weak self] in self?.server.queue.async { self?.offerAll() } }
    }

    /// 設定を変える。つながっているスマホには、すぐ伝える
    func setRules(_ new: Rules) {
        guard new != rules else { return }
        rules = new
        copies.queue.async { [copies] in copies.maxBytes = new.maxBytes }
        for session in sessions.values {
            session.connection.send(.rules, new.message)
            offer(session) // 時間切れだったものを、渡せるようになったかもしれない
        }
    }

    // ---- スマホから届いたもの ----

    private func receive(_ connection: PhoneConnection, _ kind: Kind, _ payload: Data) -> LinkServer.Handling {
        guard let session = sessions[ObjectIdentifier(connection)] else { return .refused("終了") }
        let bytes = [UInt8](payload.prefix(Wire.copyHead))
        switch kind {
        case .request where payload.isEmpty:
            session.isReady = true
            server.debug("request", ["phone": connection.name, "ttl_s": rules.lifetime], nil)
            offer(session)
        case .received where payload.count == 5:
            answered(session, number: Wire.number(bytes[0..<4]), result: CopyClock.Result(rawValue: bytes[4]) ?? .failed)
        case .copy:
            guard payload.count > Wire.copyHead else { return .refused("中身が空です") }
            let data = Data(payload.dropFirst(Wire.copyHead))
            guard let text = String(data: data, encoding: .utf8) else { return .refused("文字として読めません") }
            take(session, number: Wire.number(bytes[0..<4]), data, length: text.unicodeScalars.count,
                 age: Wire.number(bytes[4..<8]))
        default:
            return .refused("知らない種類のデータです")
        }
        return .done
    }

    private func take(_ session: Session, number: UInt32, _ data: Data, length: Int, age: UInt32) {
        // スマホも同じ確認をしてから送ってくる。伝えた設定とすれ違ったときや、スマホの不具合のために、もう一度見る
        let seconds = Double(age) / 1000
        let refused: CopyClock.Result? = data.count > rules.maxBytes ? .tooLarge
            : rules.lifetime > 0 && seconds > rules.lifetime + 1 ? .expired : nil // 送る間に過ぎた分は通す
        if let refused {
            server.debug("phone_to_mac", ["n": number, "phone": session.connection.name, "age_ms": age,
                                          "result": "\(refused)"], nil)
            server.log(refused == .tooLarge ? said("スマホのコピーは、大きすぎるので入れませんでした")
                : said("スマホのコピーは、有効時間を過ぎているので入れませんでした"))
            return session.connection.send(.received, Wire.bytes(number) + [refused.rawValue])
        }
        let copiedAt = now() - seconds
        copies.queue.async { [weak self, copies] in
            let result = copies.take(data, copiedAt: copiedAt, from: session.phone)
            let version = copies.version
            self?.server.queue.async {
                guard let self else { return }
                self.server.debug("phone_to_mac", ["n": number, "phone": session.connection.name, "age_ms": age,
                                                   "result": "\(result)", "ver": version], data)
                switch result {
                case .taken:
                    self.server.log(said("受信しました(%d文字・スマホ)", length))
                    self.onReceived(length)
                case .old: self.server.log(said("スマホのコピーは、Macのコピーより古いので入れませんでした"))
                default: self.server.log(said("スマホのコピーを、クリップボードに書けませんでした"))
                }
                session.connection.send(.received, Wire.bytes(number) + [result.rawValue])
            }
        }
    }

    // ---- スマホへ渡すもの ----

    private func offerAll() {
        sessions.values.forEach(offer)
    }

    /// 渡すものがあるか CopyClock に聞き、あれば送る。返事を待つ間は、次を渡さない
    private func offer(_ session: Session) {
        guard session.isReady, session.waiting == nil else { return }
        if session.asking { // 聞いている間に変わったかもしれないので、済んだらもう一度聞く
            session.askAgain = true
            return
        }
        session.asking = true
        let delivered = deliveries[session.phone]?.done
        let lifetime = rules.lifetime
        copies.queue.async { [weak self, copies] in
            let offer = copies.offer(to: session.phone, delivered: delivered, lifetime: lifetime)
            self?.server.queue.async { self?.offered(session, offer) }
        }
    }

    private func offered(_ session: Session, _ offer: CopyClock.Offer) {
        session.asking = false
        let again = session.askAgain
        session.askAgain = false
        guard sessions[ObjectIdentifier(session.connection)] === session else { return } // 聞いている間に切れた
        switch offer {
        case .copy(let copy):
            if deliveries[session.phone, default: Delivery()].start(copy.version, limit: limits.tries) {
                return give(session, copy) // 次は、返事が来てから聞く
            }
            server.debug("gave_up", ["ver": copy.version, "phone": session.connection.name], nil)
        case .concealed:
            server.log(said("パスワードなどの「共有しないで」の印があるため、スマホへ送りませんでした"))
        case .tooLarge(let size):
            server.log(said("大きすぎるためスマホへ送りませんでした(%dバイト)", size))
        case .nothing(let why?) where why != session.noted: // 同じ理由は1回だけ
            session.noted = why
            server.debug("not_offered", ["phone": session.connection.name, "why": why], nil)
        case .nothing:
            break
        }
        if again { self.offer(session) }
    }

    private func give(_ session: Session, _ copy: CopyClock.Copy) {
        session.number += 1
        let age = UInt32(min(max(0, (now() - copy.copiedAt) * 1000), Double(UInt32.max)))
        let timeout = DispatchWorkItem { [weak self, weak session] in
            self?.server.log(said("スマホから、コピーの返事がありません"))
            session?.connection.end(.cut("コピーの返事がない")) // つなぎ直したときに、もう一度渡す
        }
        session.waiting = Waiting(number: session.number, version: copy.version,
                                  length: String(decoding: copy.data, as: UTF8.self).unicodeScalars.count,
                                  manual: copy.manual, timeout: timeout)
        server.queue.asyncAfter(deadline: .now() + limits.answer, execute: timeout)
        server.debug("mac_to_phone", ["ver": copy.version, "n": session.number, "phone": session.connection.name,
                                      "age_ms": age, "manual": copy.manual,
                                      "attempt": deliveries[session.phone]?.tries ?? 0], copy.data)
        session.noted = nil
        session.sentAt = now()
        session.connection.send(.copy, Wire.bytes(session.number) + Wire.bytes(age) + copy.data)
    }

    private func answered(_ session: Session, number: UInt32, result: CopyClock.Result) {
        guard let waiting = session.waiting, waiting.number == number else { return }
        waiting.timeout.cancel()
        session.waiting = nil
        deliveries[session.phone]?.done = waiting.version
        server.debug("phone_answered", ["ver": waiting.version, "n": number, "phone": session.connection.name,
                                        "result": "\(result)", "took_ms": Int((now() - session.sentAt) * 1000)], nil)
        let problem: Problem?
        switch result {
        case .taken:
            server.log(waiting.manual ? said("送信しました(%d文字・スマホ・手動)", waiting.length) : said("送信しました(%d文字・スマホ・自動)", waiting.length))
            problem = nil
            onSent(waiting.length)
        case .old:
            server.log(said("スマホのコピーのほうが新しいので、入りませんでした"))
            problem = .phoneIsNewer
        default:
            server.log(said("スマホがクリップボードに書けませんでした"))
            problem = .phoneFailed
        }
        finish(waiting.version, problem)
        offer(session)
    }

    // ---- メニューの「送る」 ----

    /// 今の中身を送り、スマホの返事まで待つ。うまくいけば nil。done は LinkServer の列で呼ばれる
    public func sendNow(_ done: @escaping (Problem?) -> Void) {
        copies.queue.async { [weak self, copies] in
            let push = copies.push()
            self?.server.queue.async { self?.pushed(push, done) }
        }
    }

    private func pushed(_ push: CopyClock.Push, _ done: @escaping (Problem?) -> Void) {
        switch push {
        case .concealed: done(.concealed)
        case .unreadable: done(.unreadable)
        case .empty: done(.empty)
        case .tooLarge(let size): done(.tooLarge(size))
        case .ready where sessions.isEmpty:
            done(.noPhone)
        case .ready(let version):
            senders.append((version, done))
            server.queue.asyncAfter(deadline: .now() + limits.answer) { [weak self] in
                self?.finish(version, .noAnswer)
            }
            offerAll()
        }
    }

    private func finish(_ version: Int, _ problem: Problem?) {
        let finished = senders.filter { $0.version == version }
        senders.removeAll { $0.version == version }
        finished.forEach { $0.done(problem) }
    }
}
