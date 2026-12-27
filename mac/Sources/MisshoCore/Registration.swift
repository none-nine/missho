import Foundation

/// QR コードに入れる、使い捨ての合言葉。1回使うか、時間が過ぎたら終わり
struct Ticket {
    let secret = randomBytes(16)
    let until: ContinuousClock.Instant // 寝ていた時間も数える時計
    /// 今この合言葉で登録している接続。途中で切れたら、また使えるようにする
    var user: ObjectIdentifier?

    init(lifetime: TimeInterval) { until = .now + .seconds(lifetime) }

    var isValid: Bool { .now < until }

    /// スマホで読むリンク。長く使う鍵は入れない。短いほど QR コードが粗くなり、読みやすい
    ///   v: つなぎ方の版  a: 接続先（複数ならコンマで区切る）  c: 証明書の指紋  t: 合言葉
    func link(hosts: [String], port: UInt16, certHash: Data) -> String {
        "missho://pair?v=\(Wire.version)&a=\(hosts.map { "\($0):\(port)" }.joined(separator: ","))"
            + "&c=\(Self.text(certHash))&t=\(Self.text(secret))"
    }

    /// リンクにそのまま入れられる形の Base64
    static func text(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
