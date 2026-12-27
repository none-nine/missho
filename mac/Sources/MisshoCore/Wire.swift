import CryptoKit
import Foundation

/// スマホとの通信の形（つなぎ方の版 2）。Android 側は `Secure.kt`・`Link.kt`・`Registration.kt`。片方だけ変えない。
///
/// どのデータも「長さ4 + 種類1 + 中身」。TLS 1.3 の中で、まず次の順に相手を確かめる:
///
///     スマホ → Mac  HELLO      受け付けられる版の範囲（最小1・最大1）+ 用件1 + 乱数32 + スマホの番号16
///     Mac → スマホ  CHALLENGE  使う版1 + 乱数32
///     スマホ → Mac  PROOF      計算した値32（鍵そのものは送らない）
///     Mac → スマホ  PROOF      計算した値32
///
/// 途中でだめなら、Mac は REFUSED（理由1 + 受け付けられる版の範囲2）を返して切る。
/// 計算には、自分の接続で実際に使った証明書も入れる。間に割り込んだ偽物は
/// 別の証明書を使うしかないので、値を中継しても合わない。
///
/// 用件が「登録」のときは、鍵の代わりに QR コードの合言葉で確かめ、そのあと次の順に続ける:
///
///     Mac → スマホ  NEW_KEY     このスマホ専用の鍵32 + Mac の名前
///     スマホ → Mac  PHONE_NAME  機種名
///     Mac → スマホ  REGISTERED  一覧に加えた。スマホは、これを受け取ってから鍵をしまう
public enum Kind: UInt8 {
    case hello = 1, challenge, proof, refused, ping, pong, copy, received, request
    case newKey, phoneName, registered, rules
}

/// REFUSED の理由
enum Refusal: UInt8 {
    case version = 1 // つなぎ方の版が合わない
    case notRegistered // このスマホは一覧にない
    case wrongProof
    case registrationClosed // QR コードの期限切れか、使い終わったもの
    case cannotSave
}

public enum Wire {
    public static let port: UInt16 = 8766
    static let version: UInt8 = 2
    static let headSize = 5
    /// 相手の確認が済むまでに受け取る大きさの上限
    static let smallLimit = 64
    /// COPY の先頭: 番号4 + 何ミリ秒前のコピーか4
    static let copyHead = 8
    /// これより大きいものは、設定にかかわらず扱わない（Android のクリップボードに入るのが、約1MB まで）
    static let copyLimit = 1_000_000
    static let nonceSize = 32
    static let phoneNumberSize = 16
    static let keySize = 32
    /// 名前の上限（バイト）
    static let nameLimit = 200

    static func frame(_ kind: Kind, _ payload: Data = Data()) -> Data {
        var data = Data(capacity: headSize + payload.count)
        data.append(bytes(UInt32(payload.count)))
        data.append(kind.rawValue)
        data.append(payload)
        return data
    }

    /// 先頭の5バイトから、中身の長さと種類の番号を取り出す
    static func readHead(_ head: Data) -> (size: Int, kind: UInt8) {
        let bytes = [UInt8](head)
        return (Int(number(bytes[..<4])), bytes[4])
    }

    /// 数を、大きい桁から順に4バイトで表す
    static func bytes(_ number: UInt32) -> Data {
        withUnsafeBytes(of: number.bigEndian) { Data($0) }
    }

    static func number(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        bytes.reduce(0) { $0 << 8 | UInt32($1) }
    }

    /// 送る名前。長すぎれば、文字の途中で切れないように縮める
    static func nameBytes(_ name: String) -> Data {
        var name = name
        while name.utf8.count > nameLimit { name.removeLast() }
        return Data(name.utf8)
    }

    /// 画面に出す名前。改行や、文字の向きを変える記号などを除き、長すぎるものは切る。空なら nil
    static func name(_ data: Data) -> String? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let clean = String(String.UnicodeScalarView(text.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0)
        })).trimmingCharacters(in: .whitespaces)
        // 1文字に記号をいくつも重ねると、上下の行まではみ出す。重ねる数も限る
        var name = String(clean.prefix(Receiver.nameLimit).map { String(String.UnicodeScalarView($0.unicodeScalars.prefix(marksLimit))) }.joined())
        while name.utf8.count > nameLimit { name.removeLast() }
        return name.isEmpty ? nil : name
    }

    private static let marksLimit = 4
}

/// HELLO の中身
struct Hello {
    enum Purpose: UInt8 { case link = 0, register }

    enum Reading {
        case hello(Hello)
        case otherVersion
        case broken
    }

    static let size = 3 + Wire.nonceSize + Wire.phoneNumberSize
    /// 版の範囲を伝えなかった、最初の版の長さ
    private static let firstVersionSize = Wire.nonceSize + Wire.phoneNumberSize

    let raw: Data
    let purpose: Purpose
    var phone: Data { raw.suffix(Wire.phoneNumberSize) }

    /// 版が違えば、そのあとの形も違うかもしれない。版の範囲だけを先に見る
    static func read(_ data: Data) -> Reading {
        let bytes = [UInt8](data)
        if bytes.count == firstVersionSize { return .otherVersion }
        guard bytes.count >= 3, bytes[0] <= bytes[1] else { return .broken }
        guard (bytes[0]...bytes[1]).contains(Wire.version) else { return .otherVersion }
        guard bytes.count == size, let purpose = Purpose(rawValue: bytes[2]) else { return .broken }
        return .hello(Hello(raw: data, purpose: purpose))
    }
}

/// 相手の確認に使う鍵。スマホごとの鍵か、QR コードの使い捨ての合言葉。どちらも Mac が乱数で作る
struct LinkKey {
    private static let label = "missho-link-v2"

    enum Role: String { case phone, mac }

    private let key: SymmetricKey

    init(_ secret: Data) { key = SymmetricKey(data: secret) }

    /// 役割（phone / mac）を入れ、相手の値をそのまま送り返す手口を防ぐ
    private func message(_ role: Role, certHash: Data, hello: Data, challenge: Data) -> Data {
        Data("\(Self.label)|\(role.rawValue)|".utf8) + certHash + hello + challenge
    }

    func proof(_ role: Role, certHash: Data, hello: Data, challenge: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(
            for: message(role, certHash: certHash, hello: hello, challenge: challenge), using: key))
    }

    /// 比べる時間から値を推測されないよう、標準の比べ方を使う
    func isValid(_ proof: Data, _ role: Role, certHash: Data, hello: Data, challenge: Data) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(
            proof, authenticating: message(role, certHash: certHash, hello: hello, challenge: challenge), using: key)
    }
}

func randomBytes(_ count: Int) -> Data {
    var generator = SystemRandomNumberGenerator() // 暗号に使える乱数
    return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
}
