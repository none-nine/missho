import Foundation
import Network
import Testing
@testable import MisshoCore

/// 使い終わったら消える、試験用のフォルダ
private final class Folder {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("missho-" + UUID().uuidString)
    init() { try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
    func file(_ name: String) -> URL { url.appendingPathComponent(name) }
}

private final class FakeNetwork: NetworkProbe {
    var routers: [String: String] = ["en7": "home"]
    var list = [Interface(name: "en7", address: 0xC0A80A02, mask: 0xFFFFFF00)] // 192.168.10.2
    var checks = 0
    func interfaces() -> [Interface] { checks += 1; return list }
    func router(of interface: Interface) -> Router? { routers[interface.name].map { Router(mac: $0, address: 0xC0A80A01) } }
    func isWiFi(_ interface: Interface) -> Bool { interface.name == "en7" }
}

private func text(_ file: URL) throws -> String { try String(contentsOf: file, encoding: .utf8) }
private func mode(_ file: URL) throws -> Int? {
    try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
}

struct HomeNetworkTests {
    private let folder = Folder()
    private let network = FakeNetwork()
    private let home: HomeNetwork

    init() { home = HomeNetwork(probe: network, file: StoredFile(folder.file("networks")), keep: -1) } // 毎回調べ直す

    /// そのルーターの場所で登録する
    private func record(_ router: String, name: String = "") throws {
        let before = network.routers
        network.routers = ["en7": router]
        #expect(try home.addCurrent(name: name))
        network.routers = before
    }

    /// 断った理由の種類。受け付けたら nil
    private func refusal(_ client: String = "192.168.10.9", _ local: String = "192.168.10.2") -> String? {
        switch home.admission(.init(client: IPv4Address(client)!, local: IPv4Address(local)!)) {
        case .allow: return nil
        case .refuse(let kind, _): return kind
        case .refuseQuietly: return "quiet"
        }
    }

    @Test func 自宅の中だけ受け付ける() throws {
        #expect(refusal() == "home") // まだ記録がない
        try record("home")
        #expect(refusal() == nil)
        #expect(refusal("10.0.0.5") == "network") // 別の範囲
        #expect(refusal("192.168.10.9", "192.168.20.2") == "network") // 別の入口（VPN など）
        #expect(refusal("192.168.10.9", "127.0.0.1") == "network")
        #expect(refusal("127.0.0.1", "127.0.0.1") == nil) // Mac 自身
        network.routers = ["en7": "other"]
        #expect(refusal() == "network")
        network.routers = [:]
        #expect(refusal() == "gateway")
    }

    @Test func 断る前に_1秒に1回まで調べ直す() throws {
        try record("home")
        var time = 100.0
        let home = HomeNetwork(probe: network, file: StoredFile(folder.file("networks")), now: { time })
        func isAllowed() -> Bool {
            if case .allow = home.admission(.init(client: IPv4Address("192.168.10.9")!, local: IPv4Address("192.168.10.2")!)) { return true }
            return false
        }
        network.routers = [:] // 起きた直後で、まだルーターがわからない
        #expect(home.status == .unknown)
        network.routers = ["en7": "home"]
        time += 0.5
        #expect(!isAllowed()) // 調べたばかり
        time += 0.6
        #expect(isAllowed() && home.status == .home) // 10秒待たずに受け付ける
        network.routers = ["en7": "other"]
        time += 11
        #expect(!isAllowed())
        let before = network.checks
        for _ in 0..<5 { _ = isAllowed() }
        #expect(network.checks == before) // 続けて来ても、毎回は調べない
    }

    @Test func 別の接続のルーターで判定しない() throws {
        try record("home")
        network.list.append(Interface(name: "en8", address: 0xC0A81402, mask: 0xFFFFFF00)) // 192.168.20.2
        network.routers["en8"] = "other"
        #expect(refusal() == nil)
        #expect(refusal("192.168.20.9", "192.168.20.2") == "network")
        #expect(home.homeInterfaces == ["en7"])
        #expect(home.status == .home)
    }

    @Test func 状態() throws {
        #expect(home.status == .noHome)
        try record("home")
        #expect(home.status == .home)
        network.routers = ["en7": "other"]
        #expect(home.status == .away && home.homeInterfaces.isEmpty)
        network.routers = [:]
        #expect(home.status == .unknown)
        network.list = []
        #expect(home.status == .unknown)
    }

    @Test func 複数の場所を登録し_1つだけ外す() throws {
        try record("home", name: " 自宅\n")
        try record("office", name: "職場")
        try record("home", name: "二重") // 同じ場所は増えない
        #expect(home.networks.map(\.name) == ["自宅", "職場"])
        #expect(try mode(folder.file("networks")) == 0o600)
        #expect(refusal() == nil)
        network.routers = ["en7": "office"]
        #expect(refusal() == nil)
        try home.remove("office")
        #expect(refusal() == "network" && home.status == .away)
        network.routers = ["en7": "home"]
        #expect(home.status == .home)
        #expect(HomeNetwork(probe: network, file: StoredFile(folder.file("networks"))).networks.map(\.name) == ["自宅"]) // 起動し直しても残る
    }

    @Test func 登録数の上限() throws {
        for index in 0..<Receiver.networksLimit { try record("place\(index)") }
        network.routers = ["en7": "多すぎ"]
        #expect(throws: HomeNetwork.Full.self) { try home.addCurrent(name: "") }
        network.routers = ["en7": "place0"]
        #expect(try home.addCurrent(name: "")) // 登録済みの場所は、そのまま
        #expect(home.networks.count == Receiver.networksLimit)
    }

    @Test func わからない場所や_見せたものと違う場所は登録しない() throws {
        #expect(try !home.addCurrent(name: "", expected: "other"))
        network.routers = [:]
        #expect(try !home.addCurrent(name: ""))
        #expect(home.networks.isEmpty && home.current == nil)
    }

    @Test func 今いる場所() throws {
        #expect(home.current == CurrentNetwork(isWiFi: true, address: "192.168.10.1", router: "home", isTrusted: false))
        network.list.append(Interface(name: "en8", address: 0xC0A81402, mask: 0xFFFFFF00))
        try record("wired")
        network.routers = ["en7": "home", "en8": "wired"]
        #expect(home.current?.router == "wired" && home.current?.isTrusted == true && home.current?.isWiFi == false)
    }

    @Test func 前の版の記録を1回だけ引き継ぐ() throws {
        try "home\n".write(to: folder.file("old"), atomically: true, encoding: .utf8)
        func open() -> HomeNetwork { HomeNetwork(probe: network, file: StoredFile(folder.file("new")), old: folder.file("old"), keep: -1) }
        let first = open()
        #expect(first.networks.map(\.router) == ["home"] && first.status == .home)
        try first.remove("home")
        #expect(open().networks.isEmpty) // 外したものが、戻ってこない
        #expect(try text(folder.file("old")) == "home\n")
    }

    @Test func 調べた結果を少しの間使い回す() {
        var time = 0.0
        let home = HomeNetwork(probe: network, file: StoredFile(folder.file("networks")), keep: 10, now: { time })
        _ = (home.status, home.status)
        #expect(network.checks == 1)
        time = 11
        _ = home.status
        #expect(network.checks == 2)
    }
}

struct SystemNetworkTests {
    private func run(_ command: String, _ arguments: [String]) throws -> String {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: command)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: output, as: UTF8.self)
    }

    /// 今の Mac で、macOS のコマンドの答えと比べる。値は表示しない
    @Test func コマンドの答えと同じ() throws {
        let network = SystemNetwork()
        for interface in network.interfaces() {
            let address = IPv4Address(withUnsafeBytes(of: interface.address.bigEndian) { Data($0) })!
            #expect(try run("/sbin/ifconfig", [interface.name]).contains("inet \(address) netmask 0x" + String(format: "%08x", interface.mask)))
            let route = try run("/sbin/route", ["-n", "get", "-ifscope", interface.name, "default"])
            guard let line = route.split(separator: "\n").first(where: { $0.contains("gateway: ") }),
                  let router = line.split(separator: " ").last else {
                #expect(network.router(of: interface) == nil)
                continue
            }
            let found = try run("/usr/sbin/arp", ["-n", String(router)]).split(separator: " ")
            let expected = found.count > 3 && found[3].contains(":")
                ? found[3].split(separator: ":").map { $0.count == 1 ? "0" + $0 : String($0) }.joined(separator: ":") : nil
            let same = network.router(of: interface)?.mac == expected
            #expect(same)
        }
    }

    /// 今の Mac の接続が Wi-Fi か有線かを、macOS のコマンドの答えと比べる
    @Test func WiFiと有線を見分ける() throws {
        let network = SystemNetwork()
        let ports = try run("/usr/sbin/networksetup", ["-listallhardwareports"])
        for interface in network.interfaces() {
            #expect(network.isWiFi(interface) == ports.contains("Hardware Port: Wi-Fi\nDevice: \(interface.name)\n"))
        }
    }

    @Test func 家庭の中の範囲() {
        func isPrivate(_ text: String) -> Bool { SystemNetwork.isPrivate(IPv4Address(text)!.number) }
        #expect(["10.1.2.3", "172.16.0.1", "172.31.255.1", "192.168.255.1"].allSatisfy(isPrivate))
        #expect(!["11.0.0.1", "172.15.0.1", "172.32.0.1", "192.169.0.1", "169.254.1.1", "203.0.113.1"].contains(where: isPrivate))
    }
}

struct SmallPartsTests {
    @Test func 回数の制限は相手ごと() {
        var rate = RateLimiter(limit: 3)
        // 書き換わる値は #expect の中で直接呼べないので、先に答えを並べる
        let answers = [(1, 0), (1, 1), (1, 2), (1, 59), (2, 59), (1, 60), (1, 60.5)].map { rate.allow($0.0, at: $0.1) }
        // 4回目は断る。別の相手はよい。60秒には、最初の1回が1分より前になっている
        #expect(answers == [true, true, true, false, true, true, false])
    }

    /// 画面を消したまま裏で長く起きていても断る。画面がついてから数え、時間がたてば受け入れる
    @Test func 眠ったあとの安全弁() {
        var (dark, time) = (true, 1000.0)
        var guardian = SleepGuard(limit: 60, isDisplayAsleep: { dark }, now: { time })
        func check(_ expected: Bool, _ place: SourceLocation = #_sourceLocation) {
            let asleep = guardian.isAsleep()
            #expect(asleep == expected, sourceLocation: place)
        }
        check(false) // 眠る知らせのあとでなければ、画面が消えていても受け入れる
        guardian.sleep()
        for _ in 0..<3 {
            time += 3600
            check(true)
        }
        dark = false
        time += 59
        check(true)
        time += 1
        check(false)
        dark = true
        time += 3600
        check(false)
        guardian.sleep()
        guardian.wake()
        check(false)
    }
}

private final class FakeAnnouncer: Announcer {
    final class Shown: Announcement {
        let close_: () -> Void
        init(_ close: @escaping () -> Void) { close_ = close }
        func close() { close_() }
    }
    var shown: [String] = []
    var opened = 0
    var refuse: Int32 = 0
    var fail: ((Int32) -> Void)?

    func open(interface: String, port: UInt16, queue: DispatchQueue, onFailure: @escaping (Int32) -> Void) throws -> Announcement {
        if refuse != 0 { throw AnnounceError(code: refuse) }
        opened += 1
        shown.append(interface)
        fail = onFailure
        return Shown { [unowned self] in shown.removeAll { $0 == interface } }
    }
}

struct BeaconTests {
    private let mac = FakeAnnouncer()
    private let beacon: Beacon

    init() { beacon = Beacon(announcer: mac, port: 1, queue: .main) }

    @Test func 言われた接続だけで公開する() {
        beacon.show(on: ["en1"])
        beacon.show(on: ["en1"])
        #expect(mac.shown == ["en1"] && mac.opened == 1)
        beacon.show(on: ["en0"])
        #expect(mac.shown == ["en0"])
        beacon.show(on: [])
        #expect(mac.shown == [])
    }

    @Test func だめなら次にやり直し_記録は1回() {
        var logs: [String] = []
        beacon.log = { logs.append($0) }
        mac.refuse = -65570
        beacon.show(on: ["en1"])
        beacon.show(on: ["en1"])
        #expect(logs.count == 1)
        mac.refuse = 0
        beacon.show(on: ["en1"])
        #expect(mac.shown == ["en1"])
        mac.fail?(-65563) // あとからだめになった
        #expect(mac.shown == [] && logs.count == 2)
        beacon.show(on: ["en1"])
        #expect(mac.shown == ["en1"] && mac.opened == 2)
    }
}

struct JournalTests {
    private let folder = Folder()

    @Test func 日時を付けて足し_大きくなったら新しい半分を残す() throws {
        let file = folder.file("log")
        let journal = Journal(file: file, limit: 1000)
        for number in 0..<100 { journal.log("記録\(number)") }
        let lines = try text(file).split(separator: "\n")
        #expect(try Data(contentsOf: file).count <= 1000)
        #expect(lines.last?.hasSuffix(" 記録99") == true)
        #expect(lines.allSatisfy { $0.range(of: #"^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d 記録\d+$"#, options: .regularExpression) != nil })
        #expect(try mode(file) == 0o600)
    }

    @Test func 詳しい記録は_スイッチがある間だけ() throws {
        let (file, detail, on) = (folder.file("log"), folder.file("detail"), folder.file("on"))
        let journal = Journal(file: file, detail: detail, detailSwitch: on)
        journal.debug("x")
        #expect(!FileManager.default.fileExists(atPath: detail.path))
        try Data().write(to: on)
        journal.debug("copy", ["n": 3], text: Data("今日の天気は晴れ、ところにより一時雨でしょう".utf8))
        let line = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: detail)) as? [String: Any])
        #expect(line["ev"] as? String == "copy" && line["n"] as? Int == 3 && line["len"] as? Int == 22)
        #expect(line["head"] as? String == "今日の天気は晴れ、ところにより一時雨でし")
        #expect(try mode(detail) == 0o600)
    }

    @Test(arguments: [("correcthorse", "cor***"), ("123456", "***"), ("4111 1111 1111 1111", "411***"), ("p@ss1", "***"),
                      ("https://example.com/abcdef", "https://example.com/"), ("  hello world\n", "hello world"), ("", "")])
    func 秘密に見えるものは短くする(_ text: String, _ head: String) {
        #expect(Journal.head(text) == head)
    }
}
