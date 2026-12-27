import AppKit
import Foundation
import Testing
@testable import MisshoCore

private final class FakeClipboard: Clipboard {
    var changeCount = 5
    var data = Data("before".utf8)
    var isConcealed = false
    var unreadable = false
    var broken = false
    var torn = false // 中身を消したところで失敗する

    func read() -> Data? { unreadable ? nil : data }

    func write(_ text: Data) -> Bool {
        if broken { return false }
        if torn {
            (data, changeCount) = (Data(), changeCount + 1)
            return false
        }
        copy(text)
        return true
    }

    func copy(_ text: Data) {
        data = text
        changeCount += 2
    }

    func copy(_ text: String) { copy(Data(text.utf8)) }
}

/// 時刻を自分で進める、1件ごとの試験の道具
private final class Mac {
    let board = FakeClipboard()
    var time = 1000.0
    var told = 0
    private(set) lazy var copies = CopyClock(clipboard: board, now: { [unowned self] in time })
    let a = Data(repeating: 1, count: 16), b = Data(repeating: 2, count: 16)

    init() { copies.onChange = { [unowned self] in told += 1 } }

    func take(_ text: String, ago: Double = 0, from phone: Data? = nil) -> CopyClock.Result {
        copies.take(Data(text.utf8), copiedAt: time - ago, from: phone ?? a)
    }

    /// Mac でコピーして、落ち着くまで待つ
    func copy(_ text: String) {
        board.copy(text)
        copies.tell()
        time += 1
        copies.tell()
    }

    func offered(to phone: Data? = nil, delivered: Int? = nil, lifetime: Double = 120) -> String? {
        guard case .copy(let copy) = copies.offer(to: phone ?? a, delivered: delivered, lifetime: lifetime) else { return nil }
        return String(decoding: copy.data, as: UTF8.self)
    }
}

struct TakeTests {
    private let mac = Mac()

    @Test func スマホのコピーが入る() {
        #expect(mac.take("こんにちは😀\n2行目") == .taken)
        #expect(mac.board.data == Data("こんにちは😀\n2行目".utf8))
    }

    @Test func Macのほうが新しければ断る() {
        mac.board.copy("mac") // 見回りがまだ気づいていないコピーも、新しいとみなす
        #expect(mac.take("old", ago: 3) == .old)
        #expect(mac.take("同時") == .old)
        #expect(mac.board.data == Data("mac".utf8))
        mac.time += 10
        #expect(mac.take("new", ago: 3) == .taken)
    }

    @Test func 届いた時刻ではなくコピーした時刻で比べる() {
        #expect(mac.take("60秒前", ago: 60) == .taken)
        mac.copies.tell() // 自分の書き込みを、Mac のコピーと取り違えない
        #expect(mac.take("30秒前", ago: 30) == .taken)
        #expect(mac.take("40秒前", ago: 40) == .old)
    }

    @Test func 同じ中身は書き直さない() {
        #expect(mac.take("same", ago: 1) == .taken)
        let count = mac.board.changeCount
        #expect(mac.take("same") == .taken)
        #expect(mac.take("same", ago: 1) == .taken) // 返事が届かず、送り直されたもの
        #expect(mac.board.changeCount == count)
    }

    @Test func 読めない間は書かない() {
        mac.board.unreadable = true
        #expect(mac.take("x") == .failed)
        #expect(mac.board.data == Data("before".utf8))
    }

    @Test func 書けなければ失敗と答え_次は入る() {
        mac.board.broken = true
        #expect(mac.take("x") == .failed)
        mac.board.broken = false
        #expect(mac.take("x") == .taken)
    }

    @Test func 書きかけをMacのコピーと数えない() {
        mac.board.torn = true
        #expect(mac.take("x", ago: 1) == .failed)
        mac.board.torn = false
        mac.copies.tell()
        #expect(mac.take("x", ago: 2) == .taken)
        #expect(mac.board.data == Data("x".utf8))
    }
}

struct OfferTests {
    private let mac = Mac()

    @Test func Macのコピーを渡す() {
        #expect(mac.offered() == nil) // 動き始める前のコピーは、いつのものかわからない
        mac.copy("x")
        #expect(mac.told == 1)
        #expect(mac.offered() == "x")
        #expect(mac.offered(delivered: mac.copies.version) == nil)
        mac.copies.tell()
        #expect(mac.told == 1) // 同じコピーを何度も知らせない
    }

    @Test func 落ち着くまで渡さない() {
        mac.board.copy("x")
        mac.copies.tell()
        mac.time += 0.4
        mac.board.isConcealed = true // 印が遅れて付いた
        mac.copies.tell()
        #expect(mac.told == 0 && mac.offered() == nil)
        mac.time += 0.2
        guard case .concealed = mac.copies.offer(to: mac.a, delivered: nil, lifetime: 0) else {
            Issue.record("印の付いたコピーを断っていない")
            return
        }
        mac.board.isConcealed = false
        #expect(mac.offered() == nil) // 一度断ったものは、印が消えても渡さない
    }

    @Test func 生存時間() {
        mac.copy("x")
        mac.time += 89
        #expect(mac.offered(lifetime: 60) == nil)
        #expect(mac.offered(lifetime: 120) == "x")
        mac.time += 100_000
        #expect(mac.offered(lifetime: 0) == "x") // 0 は無制限
    }

    @Test func 届いたスマホへは返さず_別のスマホへは渡す() {
        #expect(mac.take("aから", ago: 5, from: mac.a) == .taken)
        mac.time += 1
        #expect(mac.offered(to: mac.a) == nil)
        #expect(mac.offered(to: mac.b) == "aから")
        #expect(mac.offered(to: mac.b, lifetime: 3) == nil) // 届いた時刻ではなく、コピーした時刻から数える
    }

    @Test func 空と大きすぎるものは渡さない() {
        for text in ["", "  \n\t"] {
            mac.copy(text)
            #expect(mac.offered() == nil)
        }
        mac.copy(String(repeating: "a", count: Wire.copyLimit))
        #expect(mac.offered() != nil)
        mac.copy(String(repeating: "a", count: Wire.copyLimit + 1))
        guard case .tooLarge = mac.copies.offer(to: mac.a, delivered: nil, lifetime: 0) else {
            Issue.record("大きすぎるコピーを断っていない")
            return
        }
        #expect(mac.offered() == nil)
    }

    @Test func 読めなければ_あとでもう一度知らせる() {
        mac.copy("x")
        mac.board.unreadable = true
        #expect(mac.offered() == nil)
        mac.board.unreadable = false
        mac.copies.tell()
        #expect(mac.told == 2 && mac.offered() == "x")
    }

    @Test func 自動送信がオフでも_送るなら渡す() {
        mac.copies.autosend = false
        mac.copy("x")
        #expect(mac.offered() == nil)
        guard case .ready(let version) = mac.copies.push() else {
            Issue.record("送れない")
            return
        }
        #expect(version == mac.copies.version && mac.offered() == "x") // 落ち着くのも待たない
        mac.copy("y")
        #expect(mac.offered() == nil) // 次のコピーからは、またオフに従う
    }

    @Test func 送るは_動き始める前のコピーも_スマホから届いたものも渡す() {
        _ = mac.copies.push()
        #expect(mac.offered() == "before")
        #expect(mac.take("aから") == .old)
        mac.time += 1
        #expect(mac.take("aから") == .taken)
        _ = mac.copies.push()
        #expect(mac.offered(to: mac.a) == "aから")
    }

    @Test func 送れない理由() {
        mac.board.isConcealed = true
        guard case .concealed = mac.copies.push() else { Issue.record("印"); return }
        mac.board.isConcealed = false
        mac.board.unreadable = true
        guard case .unreadable = mac.copies.push() else { Issue.record("読めない"); return }
        mac.board.unreadable = false
        mac.board.copy(" ")
        guard case .empty = mac.copies.push() else { Issue.record("空"); return }
        mac.board.copy(Data(repeating: 0x61, count: Wire.copyLimit + 1))
        guard case .tooLarge = mac.copies.push() else { Issue.record("大きい"); return }
    }
}

/// 名前の違う、試験だけのクリップボードを使う。普段のクリップボードには触れない
struct SystemClipboardTests {
    private func withBoard(_ work: (NSPasteboard, SystemClipboard) throws -> Void) rethrows {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        try work(board, SystemClipboard(board))
    }

    @Test func 書いて読むと同じ() {
        withBoard { board, clipboard in
            for text in ["こんにちは😀\n2行目", "\u{FEFF}先頭の印", "a\r\nb", "か\u{3099}", " ", String(repeating: "a", count: 1_000_000)] {
                let count = clipboard.changeCount
                #expect(clipboard.write(Data(text.utf8)))
                #expect(clipboard.read() == Data(text.utf8))
                #expect(clipboard.changeCount > count)
            }
            board.clearContents()
            board.setString("ほかのアプリから", forType: .string)
            #expect(clipboard.read() == Data("ほかのアプリから".utf8))
            #expect(clipboard.write(Data("ほかのアプリへ".utf8)))
            #expect(board.string(forType: .string) == "ほかのアプリへ")
        }
    }

    @Test func 文字でないものは空() {
        withBoard { board, clipboard in
            board.clearContents()
            #expect(clipboard.read() == Data())
            board.setData(Data([1, 2, 3]), forType: .png)
            #expect(clipboard.read() == Data())
        }
    }

    @Test(arguments: ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"])
    func 印に気づく(_ name: String) {
        withBoard { board, clipboard in
            #expect(clipboard.write(Data("x".utf8)))
            #expect(!clipboard.isConcealed)
            board.setData(Data(), forType: .init(name))
            #expect(clipboard.isConcealed)
        }
    }
}
