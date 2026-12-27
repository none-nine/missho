// 試験用の入れ物。使い方: link-trial フォルダ 番号 [名前=値 …]
//   confirm・idle・answer・settle・sleep・registration=秒  rate=1分の回数
//   name=Mac の名前  host=QR コードに入れる接続先（仮想スマホからは、Mac が 10.0.2.2 に見える）
// 証明書・登録済みのスマホ・記録は、渡されたフォルダに置く。
// クリップボード・ネットワーク・名前の公開・画面の状態は、この中だけの代わりのもの。標準入力の1行ずつの指示で操作する:
//   copy "文章"（JSON の形）  large 大きさ  secret on|off  broken on|off  unreadable on|off  stuck on|off（書き込みが終わらない）  show
//   autosend on|off  advance 秒（時計を進める）  send（メニューの「送る」）
//   register（登録を受け付ける）  unregister（やめる）  remove 番号（16進数）  rules 秒 バイト
//   network home|away|none  sethome  display on|off  sleep  wake  sync
import Foundation
import MisshoCore
import Network

setvbuf(stdout, nil, _IOLBF, 0)

/// いくつもの列から触るので、鍵をかける
@propertyWrapper final class Locked<Value> {
    private let lock = NSLock()
    private var value: Value
    init(wrappedValue: Value) { value = wrappedValue }
    var wrappedValue: Value {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

final class TrialClipboard: Clipboard {
    @Locked var content = (count: 5, data: Data("before".utf8))
    @Locked var isConcealed = false
    @Locked var broken = false
    @Locked var unreadable = false
    @Locked var stuck = false

    var changeCount: Int { content.count }
    func read() -> Data? { unreadable ? nil : content.data }

    func write(_ text: Data) -> Bool {
        while stuck { usleep(50_000) } // クリップボードの仕組みが止まったとき
        if broken { return false }
        copy(text)
        return true
    }

    func copy(_ text: Data) {
        content = (content.count + 2, text) // 本物も、消す・書くで2回増えることがある
    }
}

final class TrialNetwork: NetworkProbe {
    @Locked var router: String? = "00:00:5e:00:53:01"
    func interfaces() -> [Interface] { [Interface(name: "en7", address: 0xC0A80A02, mask: 0xFFFFFF00)] }
    func router(of interface: Interface) -> Router? { router.map { Router(mac: $0, address: 0xC0A80A01) } }
    func isWiFi(_ interface: Interface) -> Bool { true }
}

final class TrialAnnouncer: Announcer {
    private final class Shown: Announcement {
        func close() { print("名前: なし") }
    }
    func open(interface: String, port: UInt16, queue: DispatchQueue, onFailure: @escaping (Int32) -> Void) -> Announcement {
        print("名前: \(interface)")
        return Shown()
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count >= 2, let port = UInt16(arguments[1]) else {
    print("使い方: link-trial フォルダ 番号 [名前=値 …]")
    exit(2)
}
func option(_ name: String, _ work: (Double) -> Void) {
    arguments.first { $0.hasPrefix(name + "=") }.flatMap { Double($0.dropFirst(name.count + 1)) }.map(work)
}

var options = Receiver.Options()
options.port = port
options.host = .loopback
options.clipboardInterval = 0.05
options.networkInterval = 0.2
options.rate = 100_000
option("confirm") { options.link.confirm = $0 }
option("idle") { options.link.idle = $0 }
option("answer") { options.copy.answer = $0 }
option("settle") { options.settle = $0 }
option("sleep") { options.sleepLimit = $0 }
options.linkHost = arguments.first { $0.hasPrefix("host=") }.map { String($0.dropFirst(5)) }
option("registration") { options.registration = $0 }
option("rate") { options.rate = Int($0) }

let clipboard = TrialClipboard()
let network = TrialNetwork()
let ahead = Locked(wrappedValue: 0.0)
let dark = Locked(wrappedValue: false)
var parts = Receiver.Parts()
parts.clipboard = clipboard
parts.network = network
parts.announcer = TrialAnnouncer()
let macName = arguments.first { $0.hasPrefix("name=") }.map { String($0.dropFirst(5)) } ?? "試しのMac"
parts.macName = { macName }
parts.isDisplayAsleep = { dark.wrappedValue }
parts.now = { monotonicSeconds() + ahead.wrappedValue }

let folder = URL(fileURLWithPath: arguments[0], isDirectory: true)
func file(_ name: String) -> URL { folder.appendingPathComponent(name) }
let journal = Journal(file: file("log"), detail: file("detail"), detailSwitch: file("detail-on"))
let receiver = try Receiver(files: .init(folder: folder, isSealed: false),
                            journal: journal, options: options, parts: parts)
receiver.onListening = { result in
    guard case .ready(let port) = result else { print("待ち受けできません"); exit(1) }
    print("待ち受け: \(port)")
}
receiver.onStatus = { print("状態: \($0)") }
receiver.onBook = { print("一覧: \($0.map(\.name).joined(separator: ","))") }
receiver.onRegistered = { print("登録した: \($0.name)") }
receiver.onRegistrationExpired = { print("登録の時間切れ") }
receiver.onPhones = { print("スマホ: \($0)台") }

func run(_ line: String) {
    let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
    let value = parts.count > 1 ? parts[1] : ""
    switch parts.first {
    case "copy":
        let text = try? JSONDecoder().decode(String.self, from: Data(value.utf8))
        clipboard.copy(Data((text ?? "").utf8))
    case "large": clipboard.copy(Data(repeating: 0x61, count: Int(value) ?? 0))
    case "secret": clipboard.isConcealed = value == "on"
    case "broken": clipboard.broken = value == "on"
    case "stuck": clipboard.stuck = value == "on"
    case "unreadable": clipboard.unreadable = value == "on"
    case "show":
        let content = clipboard.content // 長いものは大きさだけ
        let text = content.data.count > 200 ? "\(content.data.count)バイト" : String(decoding: content.data, as: UTF8.self)
        print("中身: \(content.count) \(text.debugDescription)")
    case "autosend": receiver.setAutosend(value == "on")
    case "advance": ahead.wrappedValue += Double(value) ?? 0
    case "send": receiver.sendNow { print("送る: \($0.map { "\($0)" } ?? "できた")") }
    case "register": receiver.openRegistration { print("リンク: \($0 ?? "なし")") }
    case "unregister": receiver.closeRegistration()
    case "remove":
        let digits = Array(value)
        let number = Data(stride(from: 0, to: digits.count - 1, by: 2).compactMap { UInt8(String(digits[$0...($0 + 1)]), radix: 16) })
        receiver.removePhone(number) { print("外す: \($0 ? "できた" : "だめ")") }
    case "rules":
        let values = value.split(separator: " ").compactMap { Double($0) }
        receiver.setRules(Rules(lifetime: values[0], maxBytes: Int(values[1])))
    case "network": network.router = value == "none" ? nil : "00:00:5e:00:53:0" + (value == "home" ? "1" : "2")
    case "sethome": receiver.addNetwork(name: "試しの場所", expected: nil) { print("自宅の記録: \($0.map { "\($0)" } ?? "できた")") }
    case "display": dark.wrappedValue = value == "off"
    case "sleep":
        let began = monotonicSeconds()
        receiver.sleep()
        print("眠れる: \(Int((monotonicSeconds() - began) * 1000))ミリ秒")
    case "wake": receiver.wake()
    case "sync": receiver.whenSettled { print("済んだ") }
    default: print("知らない指示: \(line)")
    }
}
Thread.detachNewThread {
    while let line = readLine() { run(line) }
}
try receiver.start()
dispatchMain()
