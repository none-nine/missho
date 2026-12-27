import Foundation

/// 寝ていた時間も数える時計（秒）
public func monotonicSeconds() -> Double {
    Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1e9
}

/// Mac のクリップボードが「いつコピーされたものか」を覚え、新しいほうだけを入れる。
/// スマホへ渡してよいかも、ここで決める。覚えるのは時刻と番号だけで、中身は持たない。
///
/// クリップボードは止まることがあるので、専用の列（queue）で扱う。init のほかは、すべてその上だけで呼ぶ。
/// 番号（version）は、コピーされるか「送る」が押されるたびに増える。
public final class CopyClock {
    public enum Result: UInt8 { case taken, old, failed, expired, tooLarge } // RECEIVED の結果と同じ番号

    struct Copy {
        let version: Int
        let copiedAt: Double
        let data: Data
        /// メニューの「送る」で選ばれたもの
        let manual: Bool
    }

    enum Offer {
        case copy(Copy)
        /// why は、渡さない理由（詳しい記録用）
        case nothing(why: String?)
        /// 渡さないと決めた。同じコピーでは1回だけ返す
        case concealed
        case tooLarge(Int)
    }

    enum Push {
        case ready(version: Int)
        case concealed, unreadable, empty, tooLarge(Int)
    }

    public let queue = DispatchQueue(label: "local.missho.clipboard")
    /// 自動で送るか。オフでも、メニューの「送る」は渡す
    public var autosend = true
    /// 1回に渡せる大きさ。変えたら、大きすぎて渡さなかったものも見直す
    var maxBytes = Wire.copyLimit { didSet { refused = nil } }
    /// 新しいコピーが落ち着いたとき。queue の上で呼ばれる
    var onChange: () -> Void = {}
    /// 読み取りが拒否された・許可されたとき。queue の上で呼ばれる
    var onDenied: (Bool) -> Void = { _ in }
    private var denied = false
    /// 開発の間の詳しい記録（出来事、値）
    var debug: (String, [String: Any]) -> Void = { _, _ in }

    private let clipboard: Clipboard
    private let now: () -> Double
    /// コピーされてから渡すまで待つ時間（秒）。「共有しないで」の印は、少し遅れて付くことがある
    private let settle: Double

    private var count: Int
    private(set) var version = 0
    private var forced: Int? // メニューの「送る」で選ばれた番号
    private var refused: Int? // 渡さないと決めた番号
    private var told = 0 // onChange で知らせ終えた番号
    private var copiedAt: Double? // 動き始める前のコピーは、いつのものかわからない
    private var changedAt: Double // 変わったことに気づいた時刻（スマホから届いたものは、届いた時刻）
    private var origin: Data? // スマホから届いたものなら、そのスマホの番号
    private var torn = false // 書きかけで失敗し、まだ書き直せていない
    private var timer: DispatchSourceTimer?

    public init(clipboard: Clipboard, settle: Double = 0.5, now: @escaping () -> Double = monotonicSeconds) {
        self.clipboard = clipboard
        self.settle = settle
        self.now = now
        count = clipboard.changeCount
        changedAt = now()
    }

    /// 見回りを始める
    public func start(interval: Double = 0.5) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(Int(interval * 100)))
        timer.setEventHandler { [weak self] in self?.tell() }
        timer.resume()
        self.timer = timer
    }

    /// 見回りをやめる
    func stop() {
        timer?.cancel()
        timer = nil
    }

    /// 読み取りの許可が変わっていれば知らせる
    func checkAccess() {
        guard clipboard.isDenied != denied else { return }
        denied.toggle()
        onDenied(denied)
    }

    /// 変わっていれば、今コピーされたものとして時刻を覚える
    private func look() {
        let current = clipboard.changeCount
        guard current != count else { return }
        let time = now()
        (count, copiedAt, changedAt, origin) = (current, time, time, nil)
        version += 1
        debug("mac_copied", ["ver": version]) // 印はあとから付くことがあるので、中身はまだ残さない
    }

    /// 変わってから落ち着いていれば、1回だけ知らせる
    func tell() {
        look()
        guard version != told, now() - changedAt >= settle else { return }
        told = version
        onChange()
    }

    /// スマホのコピーのほうが新しければ入れる。同時なら Mac を優先する
    func take(_ data: Data, copiedAt time: Double, from phone: Data) -> Result {
        look() // 見回りの間に Mac でコピーされていたら、そちらが新しい
        let current = clipboard.read()
        if let copiedAt, time <= copiedAt {
            // 返事だけが途中で消えて、同じものがもう一度届くことがある
            return current == data ? .taken : .old
        }
        // 読めないときは書かない（書くときは先に中身を消すので、途中で失敗すると空になる）。
        // 同じ中身なら書かず、変更の番号を増やさない
        guard let current else { return .failed }
        if current != data, !clipboard.write(data) {
            if clipboard.changeCount != count { // 自分の書きかけ。Mac で新しくコピーされたと数えない
                (count, torn) = (clipboard.changeCount, true)
            }
            return .failed
        }
        if clipboard.changeCount != count || torn { version += 1 }
        // 届いた時刻ではなく、スマホでコピーした時刻で覚える
        (count, copiedAt, torn) = (clipboard.changeCount, time, false)
        (changedAt, origin) = (now(), phone)
        return .taken
    }

    /// スマホへ渡すコピー。delivered はそのスマホに渡し終えた番号、lifetime は生存時間（秒。0は無制限）
    func offer(to phone: Data, delivered: Int?, lifetime: Double) -> Offer {
        look()
        guard version != delivered else { return .nothing(why: "渡し済み") }
        guard let copiedAt else { return .nothing(why: "コピーの時刻がわからない") }
        guard version != refused else { return .nothing(why: "渡さないと決めたもの") }
        guard origin != phone else { return .nothing(why: "このスマホから届いたもの") }
        // 落ち着いたら onChange で知らせる
        guard now() - changedAt >= settle else { return .nothing(why: "落ち着くのを待つ") }
        guard lifetime == 0 || now() - copiedAt <= lifetime else { return .nothing(why: "生存時間切れ") }
        guard autosend || version == forced else { return .nothing(why: "自動送信がオフ") }
        if clipboard.isConcealed {
            refused = version
            return .concealed
        }
        guard let data = clipboard.read() else {
            told = version - 1 // 次の見回りで、もう一度知らせる
            return .nothing(why: nil)
        }
        guard clipboard.changeCount == count else { return .nothing(why: nil) } // 読む間に変わった。次の見回りで知らせる
        if Self.isBlank(data) || data.count > maxBytes {
            refused = version // 画像など文字でないもの、空、大きすぎるもの
            return data.count > maxBytes ? .tooLarge(data.count) : .nothing(why: nil)
        }
        return .copy(Copy(version: version, copiedAt: copiedAt, data: data, manual: version == forced))
    }

    /// メニューの「送る」。今の中身を、今コピーされたものとして扱う
    func push() -> Push {
        look()
        if clipboard.isConcealed { return .concealed }
        guard let data = clipboard.read() else { return .unreadable }
        if data.count > maxBytes { return .tooLarge(data.count) }
        if Self.isBlank(data) { return .empty }
        version += 1
        (forced, told) = (version, version)
        (copiedAt, changedAt, origin) = (now(), -.infinity, nil)
        return .ready(version: version)
    }

    private static func isBlank(_ data: Data) -> Bool {
        data.allSatisfy { $0 == 0x20 || (0x09...0x0D).contains($0) }
    }
}
