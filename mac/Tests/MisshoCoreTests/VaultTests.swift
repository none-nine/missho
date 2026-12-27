import CryptoKit
import Foundation
import Testing
@testable import MisshoCore

/// Secure Enclave のある Mac でだけ動かす。1つずつ動かすのは、CPU の数だけ同時に Secure Enclave を待つと、
/// 返事を受け取る場所がなくなって止まるため（アプリは起動時に1回呼ぶだけなので、起きない）
@Suite(.serialized, .enabled(if: SecureEnclave.isAvailable)) final class VaultTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("missho-" + UUID().uuidString)
    private let words = Data("ひみつの中身".utf8)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func file(_ name: String) -> URL { folder.appendingPathComponent(name) }
    private var names: [String] { try! FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }

    @Test func 中身は見えず_開き直しても読める() throws {
        let vault = Vault(folder: folder)
        #expect(try vault.file(.phones).read() == nil)
        try vault.file(.phones).write(words)
        #expect(names == ["key", "phones.sealed"])
        #expect(try Data(contentsOf: file("phones.sealed")).range(of: words) == nil)
        for name in names {
            #expect(try FileManager.default.attributesOfItem(atPath: file(name).path)[.posixPermissions] as? Int == 0o600)
        }
        #expect(try Vault(folder: folder).file(.phones).read() == words)
    }

    @Test func 前の版のファイルを引き継いで消す() throws {
        for name in ["phones.json", "networks.json", "certificate.pem"] { try Data(name.utf8).write(to: file(name)) }
        let vault = Vault(folder: folder)
        #expect(names == ["certificate.sealed", "key", "networks.sealed", "phones.sealed"])
        #expect(try vault.file(.phones).read() == Data("phones.json".utf8))
        #expect(try vault.file(.certificate).read() == Data("certificate.pem".utf8))
    }

    @Test func 途中で止まったら元のファイルからやり直す() throws {
        try words.write(to: file("phones.json"))
        try Data("書きかけ".utf8).write(to: file("phones.sealed")) // 鍵を書く前に止まった
        try Data("書きかけ".utf8).write(to: file("networks.sealed"))
        #expect(try Vault(folder: folder).file(.phones).read() == words)
        #expect(names == ["key", "phones.sealed"])
    }

    @Test func あとから置いた暗号でないファイルは使わない() throws {
        try Vault(folder: folder).file(.phones).write(words)
        try Data("にせもの".utf8).write(to: file("phones.json"))
        try Data("にせもの".utf8).write(to: file("networks.json"))
        let vault = Vault(folder: folder)
        #expect(try vault.file(.phones).read() == words)
        #expect(try vault.file(.networks).read() == nil)
    }

    @Test func 書き換えや入れ替えに気づく() throws {
        let vault = Vault(folder: folder)
        try vault.file(.phones).write(words)
        var data = try Data(contentsOf: file("phones.sealed"))
        try data.write(to: file("networks.sealed"))
        #expect(throws: (any Error).self) { try vault.file(.networks).read() } // 別の名前のもの
        data[data.count / 2] ^= 1
        try data.write(to: file("phones.sealed"))
        #expect(throws: (any Error).self) { try vault.file(.phones).read() }
    }

    @Test func 暗号の証明書が壊れたら_確認のうえで作り直せる() throws {
        let files = Receiver.Files(folder: folder)
        try files.vault.file(.phones).write(words)
        let first = try files.certificate().hash
        var broken = try Data(contentsOf: file("certificate.sealed"))
        broken[broken.count / 2] ^= 1
        for data in [broken, Data()] {
            try data.write(to: file("certificate.sealed"))
            #expect(throws: Certificate.Problem.broken) { try files.certificate() } // 勝手には作り直さない
        }
        try files.remakeCertificate()
        #expect(try files.certificate().hash != first)
        #expect(try files.vault.file(.phones).read() == words)
        #expect(names.contains("certificate.sealed.broken"))
    }

    @Test func 鍵が使えなければ_消さずによけて始め直す() throws {
        try Vault(folder: folder).file(.phones).write(words)
        try Data("別のMacの鍵".utf8).write(to: file("key"))
        let vault = Vault(folder: folder)
        #expect(try vault.file(.phones).read() == nil && vault.notes.count == 1)
        #expect(names == ["key", "key.broken", "phones.sealed.broken"])
    }

    @Test func 書けない場所なら暗号にせず_元のファイルを使う() throws {
        try words.write(to: file("phones.json"))
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        let vault = Vault(folder: folder)
        #expect(try vault.file(.phones).read() == words)
        #expect(names == ["phones.json"])
    }

    @Test func 保護は_決めていないときと読めないときはオン() throws {
        let vault = Vault(folder: folder)
        let first = Protection(file: vault.file(.protection))
        #expect(first.isOn)
        try first.set(false)
        #expect(!Protection(file: vault.file(.protection)).isOn)
        try Data("{\"isOn\":false}".utf8).write(to: file("protection.sealed"))
        #expect(Protection(file: vault.file(.protection)).isOn)
        #expect(names.contains("protection.sealed.broken"))
    }
}

struct LimitTests {
    @Test func 名前を安全な形にする() {
        func name(_ words: String) -> String? { Wire.name(Data(words.utf8)) }
        #expect(name(" 自宅\n\u{0}\u{202E}の\u{200B}Mac ") == "自宅のMac") // 改行・向きを変える記号・見えない文字
        #expect(name("%@ %s \\ \" ' <b> $(x) ; ../") == "%@ %s \\ \" ' <b> $(x) ; ../") // ただの文字として残す
        #expect(name(String(repeating: "あ", count: 100))?.count == 40)
        #expect(name("a" + String(repeating: "\u{0301}", count: 5000))!.unicodeScalars.count <= 4) // 重ねた記号
        #expect(name(String(repeating: "👍🏽", count: 40))!.utf8.count <= 200)
        #expect(name(" \n") == nil)
    }

    @Test func 登録数の上限() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("missho-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let book = PhoneBook(file: StoredFile(url), log: { _ in })
        func number(_ index: Int) -> Data { Data(repeating: UInt8(index), count: Wire.phoneNumberSize) }
        let key = Data(count: Wire.keySize)
        for index in 0..<Receiver.phonesLimit { try book.add(number(index), name: "\(index)", key: key) }
        #expect(throws: PhoneBook.Full.self) { try book.add(number(99), name: "多すぎ", key: key) }
        try book.add(number(0), name: "登録し直し", key: key) // 同じスマホは、上限でも登録し直せる
        #expect(book.phones.count == Receiver.phonesLimit && book.phones[0].name == "登録し直し")
        try book.remove(number(1))
        try book.add(number(99), name: "空いた", key: key)
    }
}
