import Foundation
import Testing
@testable import MisshoCore

struct WireTests {
    /// Python の受信で計算した値と比べる。Android のアプリも同じ計算をする
    @Test func 鍵と相手の確認の値がPythonと同じ() {
        let key = LinkKey(Data(repeating: 7, count: 32))
        func proof(_ role: LinkKey.Role) -> String {
            key.proof(role, certHash: Data(repeating: 1, count: 32), hello: Data(repeating: 2, count: 51),
                      challenge: Data(repeating: 3, count: 33)).map { String(format: "%02x", $0) }.joined()
        }
        #expect(proof(.phone) == "8d175cb2cde09aaed4c975e7471d9f4b4f73bbc2d2eda0ed944a646b559af0d2")
        #expect(proof(.mac) == "3dc26cd7c09852f3766a023683d9545f635af847816c2d44fe41f9e2fca1b921")
    }

    @Test func 長さと種類と中身の順に並ぶ() {
        let frame = Wire.frame(.copy, Data(repeating: 9, count: 0x010203))
        #expect(Array(frame.prefix(6)) == [0, 1, 2, 3, 7, 9])
        let head = Wire.readHead(frame.prefix(5))
        #expect(head.size == 0x010203 && head.kind == Kind.copy.rawValue)
        #expect(Wire.readHead(Data([255, 255, 255, 255, 1])).size == 4_294_967_295) // 負の数にならない
    }

    @Test func 名前は文字の途中で切らず_改行を除く() {
        let long = Wire.nameBytes(String(repeating: "忍", count: 100))
        #expect(long.count == 198 && String(data: long, encoding: .utf8) != nil)
        #expect(Wire.name(Data("Pixel\n 8a\u{202E}".utf8))?.contains("\n") == false)
        #expect(Wire.name(Data(" \n".utf8)) == nil)
        #expect(Wire.name(Data([0xFF])) == nil)
    }

    @Test func 設定は範囲の中に収める() throws {
        var rules = Rules(lifetime: -1, maxBytes: 5)
        #expect(rules.lifetime == 0 && rules.maxBytes == 100_000)
        rules.maxBytes = 9_000_000
        rules.lifetime = 1e9
        #expect(rules.lifetime == 86_400 && rules.maxBytes == Wire.copyLimit)
        let sent = try #require(JSONSerialization.jsonObject(with: rules.message) as? [String: Int])
        #expect(sent == ["lifetime_ms": 86_400_000, "max_bytes": 1_000_000])
    }

    @Test func 乱数は毎回違う() {
        #expect(randomBytes(32).count == 32)
        #expect(randomBytes(32) != randomBytes(32))
    }
}

struct CertificateTests {
    /// 付属の openssl が、鍵の先頭の0を省いて短く書いたものも読める
    @Test func 先頭の0を省いた短い鍵も読める() throws {
        for zeros in 0...2 {
            let number = Data(count: zeros) + Data((1...(32 - zeros)).map(UInt8.init))
            let short = number.dropFirst(zeros)
            let der = Data([0x30, 0x77, 0x02, 0x01, 0x01, 0x04, UInt8(short.count)]) + short + Data([0xA1, 0x44])
            #expect(Certificate.privateKey(der)?.rawRepresentation == number)
        }
        #expect(Certificate.privateKey(Data([0x02, 0x01, 0x01, 0x04])) == nil)
        #expect(Certificate.privateKey(Data([0x02, 0x01, 0x01, 0x04, 0x20, 0x01])) == nil)
    }

    @Test func 作った証明書は使える() throws {
        #expect(try Certificate(pem: Certificate.make()).hash.count == 32)
    }

    @Test func 証明書は作り直さず_前の版のものを引き継ぐ() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var files = Receiver.Files(folder: folder, isSealed: false)
        let old = folder.appendingPathComponent("old")
        let pem = try Certificate.make()
        try pem.write(to: old)
        files.oldCertificate = old
        let first = try files.certificate().hash
        #expect(try first == Certificate(pem: pem).hash)
        try Certificate.make().write(to: old)
        #expect(try files.certificate().hash == first)
    }

    @Test func 前の版の証明書が壊れていれば作る() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var files = Receiver.Files(folder: folder, isSealed: false)
        files.oldCertificate = folder.appendingPathComponent("old")
        try Data("壊れた".utf8).write(to: files.oldCertificate!)
        let first = try files.certificate().hash
        #expect(try files.certificate().hash == first)
    }

    @Test func 壊れたファイルや違う鍵の組は使わない() throws {
        let mark = "-----BEGIN CERTIFICATE-----"
        let (left, right) = (String(decoding: try Certificate.make(), as: UTF8.self), String(decoding: try Certificate.make(), as: UTF8.self))
        let mixed = left.components(separatedBy: mark)[0] + mark + right.components(separatedBy: mark)[1]
        for text in ["", left.components(separatedBy: mark)[0], mixed] {
            #expect(throws: Certificate.Problem.self) { try Certificate(pem: Data(text.utf8)) }
        }
    }
}
