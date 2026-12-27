import CryptoKit
import Foundation

/// 読み書きする1つのファイル。中身が暗号かどうかは、使う側は気にしない
public struct StoredFile {
    /// なければ nil。あるのに読めなければエラー
    let read: () throws -> Data?
    let write: (Data) throws -> Void
    /// 読めなかったものを、消さずに別の名前でよける
    let setAside: () -> Void

    init(read: @escaping () throws -> Data?, write: @escaping (Data) throws -> Void, setAside: @escaping () -> Void) {
        (self.read, self.write, self.setAside) = (read, write, setAside)
    }

    /// 暗号にしない、権限600のファイル
    init(_ url: URL) {
        self.init(read: { try readPrivately(url) }, write: { try writePrivately($0, to: url) }, setAside: { moveAside(url) })
    }
}

private func readPrivately(_ url: URL) throws -> Data? {
    guard FileManager.default.fileExists(atPath: url.path) else { return nil }
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    return try Data(contentsOf: url)
}

private func moveAside(_ url: URL) { _ = rename(url.path, url.path + ".broken") }

/// 登録のデータの置き場所。中身は、この Mac の Secure Enclave（鍵を外へ出さない部品）がないと作れない鍵で暗号にする。
///
/// 防ぐもの: 中身をのぞく、手で書き換える、ほかの Mac へ持ち出して読む。
/// 防げないもの: 同じ利用者として動くプログラムが、この手順をまねて読み書きすること。ファイルを消すこと。
///
/// Secure Enclave のない Mac では、暗号にしない（権限600のまま）。
public final class Vault {
    public enum Item: String, CaseIterable {
        case certificate = "certificate.pem", networks = "networks.json", phones = "phones.json", protection = "protection.json"
    }

    /// 記録に残すこと
    public private(set) var notes: [String] = []
    private let folder: URL
    private var key: SymmetricKey? // nil なら暗号にしない

    public init(folder: URL, isSealed: Bool = true) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard isSealed, SecureEnclave.isAvailable else { return }
        if FileManager.default.fileExists(atPath: keyFile.path) {
            if let key = loadKey() {
                self.key = key
                for item in Item.allCases where FileManager.default.fileExists(atPath: sealed(item).path) { unlink(plain(item).path) } // 引き継ぎの消し残し
                return
            }
            // 別の Mac から写したときなど。鍵は作り直せないので、登録からやり直す
            notes.append(said("登録のデータの鍵を使えません。登録をやり直してください"))
            moveAside(keyFile)
            Item.allCases.forEach { moveAside(sealed($0)) }
        }
        do {
            try begin()
        } catch {
            notes.append(said("登録のデータを暗号にできません。次に起動したときに、また試します"))
        }
    }

    public func file(_ item: Item) -> StoredFile {
        guard let key else { return StoredFile(plain(item)) }
        let url = sealed(item)
        return StoredFile(read: { try readPrivately(url).map { try Self.open($0, item, key) } },
                          write: { try writePrivately(Self.seal($0, item, key), to: url) },
                          setAside: { moveAside(url) })
    }

    // ---- 中身 ----

    private var keyFile: URL { folder.appendingPathComponent("key") }
    private func plain(_ item: Item) -> URL { folder.appendingPathComponent(item.rawValue) }
    private func sealed(_ item: Item) -> URL { plain(item).deletingPathExtension().appendingPathExtension("sealed") }

    /// 鍵を作り、前の版の、暗号でないファイルを引き継ぐ。鍵のファイルは最後に書く。
    /// 途中で止まっても、鍵がなければ、次に元のファイルからやり直せる
    private func begin() throws {
        let secret = try SecureEnclave.P256.KeyAgreement.PrivateKey()
        let key = try Self.key(from: secret)
        for item in Item.allCases {
            if let data = try readPrivately(plain(item)) {
                try writePrivately(Self.seal(data, item, key), to: sealed(item))
            } else {
                unlink(sealed(item).path) // 前に途中で止まったときの残り
            }
        }
        try writePrivately(secret.dataRepresentation, to: keyFile)
        // 書いたものを読み直して、元と同じだと確かめてから、元のファイルを消す
        guard let again = loadKey() else { return try undo() }
        for item in Item.allCases {
            guard let data = try readPrivately(plain(item)) else { continue }
            guard let copy = try? readPrivately(sealed(item)), (try? Self.open(copy, item, again)) == data else { return try undo() }
        }
        for item in Item.allCases where unlink(plain(item).path) == 0 { notes.append(said("登録のデータを暗号にしました: %@", "\(item)")) }
        self.key = again
    }

    private struct NotSame: Error {}
    private func undo() throws {
        unlink(keyFile.path)
        throw NotSame()
    }

    /// 一時的な失敗かもしれないので、少し待って3回まで試す
    private func loadKey() -> SymmetricKey? {
        for wait in [0.0, 0.2, 0.5] {
            Thread.sleep(forTimeInterval: wait)
            if let data = try? readPrivately(keyFile), let secret = try? SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: data),
               let key = try? Self.key(from: secret) { return key }
        }
        return nil
    }

    /// Secure Enclave の中の鍵と、その相手（自分の公開鍵）から、いつも同じ鍵を作る
    private static func key(from secret: SecureEnclave.P256.KeyAgreement.PrivateKey) throws -> SymmetricKey {
        try secret.sharedSecretFromKeyAgreement(with: secret.publicKey)
            .hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(), sharedInfo: Data("missho-vault-v1".utf8), outputByteCount: 32)
    }

    /// 名前も確かめるので、ファイルどうしを入れ替えても開かない
    private static func seal(_ data: Data, _ item: Item, _ key: SymmetricKey) throws -> Data {
        try AES.GCM.seal(data, using: key, authenticating: Data(item.rawValue.utf8)).combined!
    }

    private static func open(_ data: Data, _ item: Item, _ key: SymmetricKey) throws -> Data {
        try AES.GCM.open(.init(combined: data), using: key, authenticating: Data(item.rawValue.utf8))
    }
}

/// 「重要な編集を保護」のオン・オフ。まだ決めていないときと、読めないときは、オンとみなす
public final class Protection {
    private struct Saved: Codable { let isOn: Bool }
    private let file: StoredFile
    public private(set) var isOn = true

    public init(file: StoredFile) {
        self.file = file
        do {
            if let data = try file.read() { isOn = try JSONDecoder().decode(Saved.self, from: data).isOn }
        } catch {
            file.setAside()
        }
    }

    /// 書けたときだけ、覚えているものも変える
    public func set(_ on: Bool) throws {
        try file.write(JSONEncoder().encode(Saved(isOn: on)))
        isOn = on
    }
}
