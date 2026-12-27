import CryptoKit
import Foundation
import Security

/// TLS の証明書と秘密鍵。文字の形（PEM）で、Vault に置く
public struct Certificate {
    public enum Problem: Error {
        case unreadable, cannotMake
        /// ファイルはあるが、中身が壊れている。作り直すまで直らない
        case broken
    }

    let identity: sec_identity_t
    /// 証明書（公開してよい部分）の SHA-256。スマホはこれを覚えて、相手が同じ Mac かを確かめる
    let hash: Data

    init(pem data: Data) throws {
        guard let pem = String(data: data, encoding: .utf8),
              let der = Self.block("CERTIFICATE", in: pem),
              let certificate = SecCertificateCreateWithData(nil, der as CFData),
              let secret = Self.block("PRIVATE KEY", in: pem),
              let key = Self.privateKey(secret),
              let open = SecCertificateCopyKey(certificate).flatMap({ SecKeyCopyExternalRepresentation($0, nil) }) as Data?,
              open == key.publicKey.x963Representation, // 鍵と証明書が対になっている
              let secKey = SecKeyCreateWithData(
                key.x963Representation as CFData,
                [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
                 kSecAttrKeyClass: kSecAttrKeyClassPrivate] as CFDictionary, nil),
              let pair = SecIdentityCreate(nil, certificate, secKey),
              let identity = sec_identity_create(pair)
        else { throw Problem.unreadable } // 理由に中身を載せない
        self.identity = identity
        hash = Data(SHA256.hash(data: der))
    }

    /// 秘密鍵を取り出す。付属の openssl は、鍵の先頭が0だとその分を省いて短く書く（約256回に1回）。
    /// 標準の読み方はそれを断るので、鍵の数値だけを取り出し、省かれた0を補う
    static func privateKey(_ der: Data) -> P256.Signing.PrivateKey? {
        // 目印: 版の番号1（02 01 01）のあとに、鍵の数値（04 長さ …）が続く
        guard let mark = der.range(of: Data([0x02, 0x01, 0x01, 0x04])), mark.upperBound < der.endIndex else { return nil }
        let number = der[(mark.upperBound + 1)...].prefix(Int(der[mark.upperBound]))
        guard number.count == Int(der[mark.upperBound]), number.count <= 32 else { return nil }
        return try? P256.Signing.PrivateKey(rawRepresentation: Data(count: 32 - number.count) + number)
    }

    private static func block(_ name: String, in pem: String) -> Data? {
        guard let start = pem.range(of: "-----BEGIN \(name)-----"),
              let end = pem.range(of: "-----END \(name)-----", range: start.upperBound..<pem.endIndex)
        else { return nil }
        return Data(base64Encoded: String(pem[start.upperBound..<end.lowerBound]), options: .ignoreUnknownCharacters)
    }

    /// 新しく作る
    static func make() throws -> Data {
        // named_curve: 付属の openssl は、鍵の種類を数値の一覧で書くのが初期値。Android はそれを断る
        // 鍵は標準出力で受け取る（引数やほかのファイルに出さない）
        let openssl = Process()
        openssl.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        openssl.arguments = ["req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1",
                             "-pkeyopt", "ec_param_enc:named_curve", "-nodes", "-sha256", "-days", "36500",
                             "-subj", "/CN=Missho", "-keyout", "/dev/stdout", "-out", "/dev/stdout"]
        let output = Pipe()
        openssl.standardOutput = output
        openssl.standardError = FileHandle.nullDevice
        openssl.standardInput = FileHandle.nullDevice
        try openssl.run()
        let pem = output.fileHandleForReading.readDataToEndOfFile()
        openssl.waitUntilExit()
        guard openssl.terminationStatus == 0, !pem.isEmpty else { throw Problem.cannotMake }
        return pem
    }
}
