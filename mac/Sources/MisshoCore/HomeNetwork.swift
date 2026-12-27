import Foundation
import Network

/// 信頼するネットワーク。ルーターの MAC で見分ける
public struct TrustedNetwork: Codable, Equatable {
    public let router: String
    /// 利用者が付けた名前（「自宅」など）。なければ空
    public let name: String
    public let added: Date
}

/// 今いる場所のネットワーク
public struct CurrentNetwork: Equatable {
    public let isWiFi: Bool
    /// ルーターの IP
    public let address: String
    public let router: String
    public let isTrusted: Bool
}

/// 接続が、信頼するネットワーク（中では home と呼ぶ）の中のものかを調べる。次の2つがそろったときだけ受け付ける。
///   1. 送信元が、接続を受けた Mac の接続（en1 など）と同じ範囲にいる
///   2. その接続のルーターの MAC アドレスが、記録したもののどれかと同じ
public final class HomeNetwork {
    public enum Status {
        case home, away
        case unknown // ネットワークにつながっていない、またはルーターがわからない
        case noHome // 自宅のルーターが記録されていない

        var message: String {
            switch self {
            case .home: return said("信頼するネットワークに接続中です")
            case .away: return said("信頼するネットワークの外です(受け付けません)")
            case .unknown: return said("ネットワークを確認できません(受け付けません)")
            case .noHome: return said("ネットワークが登録されていません(受け付けません)")
            }
        }
    }

    private let probe: NetworkProbe
    private let list: SavedList<TrustedNetwork>
    private let now: () -> Double
    private let keep: Double
    private var interfaces: [(interface: Interface, router: Router?)] = []
    private var checkedAt = -Double.infinity

    /// old: 1つだけ登録できた前の版のファイル。初めて動くときに引き継ぐ。keep: 調べた結果を使い回す時間（秒）
    init(probe: NetworkProbe, file: StoredFile, old: URL? = nil, keep: Double = 10, log: (String) -> Void = { _ in },
         now: @escaping () -> Double = monotonicSeconds) {
        (self.probe, self.keep, self.now) = (probe, keep, now)
        list = SavedList(file: file, onBroken: { log(said("信頼するネットワークの記録を読めません。登録をやり直してください")) })
        if list.isNew, let old, let router = (try? String(contentsOf: old, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines), !router.isEmpty {
            try? list.save([TrustedNetwork(router: router, name: "", added: Date())])
        }
    }

    var networks: [TrustedNetwork] { list.items }

    private func isHome(_ router: Router?) -> Bool {
        router.map { router in list.items.contains { $0.router == router.mac } } ?? false
    }

    func update() {
        interfaces = probe.interfaces().map { ($0, probe.router(of: $0)) }
        checkedAt = now()
    }

    /// 見回りが止まっていても、古い情報で判定しない
    private func updateIfOld() {
        if now() - checkedAt > keep { update() }
    }

    var status: Status {
        updateIfOld()
        if list.items.isEmpty { return .noHome }
        if interfaces.contains(where: { isHome($0.router) }) { return .home }
        return interfaces.contains { $0.router != nil } ? .away : .unknown
    }

    /// 信頼するルーターにつながっている接続の名前
    var homeInterfaces: Set<String> {
        updateIfOld()
        return Set(interfaces.filter { isHome($0.router) }.map(\.interface.name))
    }

    /// 信頼するルーターにつながっている接続の IP
    var homeAddresses: [String] {
        updateIfOld()
        return interfaces.filter { isHome($0.router) }.map { dotted($0.interface.address) }
    }

    /// 今いる場所。有線と Wi-Fi の両方なら、信頼するほうを先に選ぶ。ルーターがわからなければ nil
    var current: CurrentNetwork? {
        updateIfOld()
        guard let found = interfaces.first(where: { isHome($0.router) }) ?? interfaces.first(where: { $0.router != nil }),
              let router = found.router else { return nil }
        return CurrentNetwork(isWiFi: probe.isWiFi(found.interface), address: dotted(router.address),
                              router: router.mac, isTrusted: isHome(router))
    }

    func admission(_ entry: LinkServer.Entry) -> LinkServer.Admission {
        if entry.client.isLoopback, entry.local.isLoopback { return .allow } // Mac 自身からの動作確認
        updateIfOld()
        let answer = judge(entry)
        if case .allow = answer { return answer }
        // Mac が起きた直後や場所を移った直後は、まだ前の情報かもしれない。断る前に調べ直す（続けて来ても、1秒に1回まで）
        guard now() - checkedAt >= 1 else { return answer }
        update()
        return judge(entry)
    }

    private func judge(_ entry: LinkServer.Entry) -> LinkServer.Admission {
        let (client, local) = (entry.client.number, entry.local.number)
        guard let found = interfaces.first(where: { $0.interface.address == local && $0.interface.contains(client) }) else {
            return .refuse(kind: "network", reason: said("信頼するネットワークの外からなので拒否しました: %@", "\(entry.client)"))
        }
        if list.items.isEmpty {
            return .refuse(kind: "home", reason: said("ネットワークが登録されていないので拒否しました"))
        }
        guard let router = found.router else {
            return .refuse(kind: "gateway", reason: said("ルーターを確認できないので拒否しました: %@", "\(entry.client)"))
        }
        guard isHome(router) else {
            return .refuse(kind: "network", reason: said("信頼するネットワークの外なので拒否しました: %@", "\(entry.client)"))
        }
        return .allow
    }

    struct Full: Error {}

    /// 今いる場所を、信頼するネットワークに加える。expected は、利用者に見せて確かめたルーター。
    /// 確かめる間に別の場所へ移っていたら、加えない。ルーターがわからないときと同じく false
    func addCurrent(name: String, expected: String? = nil) throws -> Bool {
        update()
        guard let here = current, expected == nil || here.router == expected else { return false }
        if !here.isTrusted {
            guard list.items.count < Receiver.networksLimit else { throw Full() }
            let name = Wire.name(Data(name.utf8)) ?? ""
            try list.save(list.items + [TrustedNetwork(router: here.router, name: name, added: Date())])
        }
        return true
    }

    /// 1つだけ外す
    func remove(_ router: String) throws { try list.save(list.items.filter { $0.router != router }) }
}

extension IPv4Address {
    var number: UInt32 { rawValue.reduce(0) { $0 << 8 | UInt32($1) } }
}

/// 本人だけが読めるファイルに書く。書きかけを読まれないよう、別の名前で書いてから入れ替える
func writePrivately(_ data: Data, to file: URL) throws {
    let made = file.path + ".new"
    unlink(made)
    let descriptor = open(made, O_WRONLY | O_CREAT | O_EXCL, 0o600)
    guard descriptor >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    defer { unlink(made) } // うまくいったあとは、もう存在しない
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    try handle.write(contentsOf: data)
    try handle.close()
    guard rename(made, file.path) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
}

/// 相手（IP）ごとに、直近1分の接続の回数を数える
struct RateLimiter {
    let limit: Int
    var window = 60.0
    private var history: [UInt32: [Double]] = [:]

    init(limit: Int) { self.limit = limit }

    mutating func allow(_ client: UInt32, at now: Double) -> Bool {
        history = history.compactMapValues { times in
            let recent = times.filter { now - $0 < window }
            return recent.isEmpty ? nil : recent
        }
        guard history[client, default: []].count < limit else { return false }
        history[client, default: []].append(now)
        return true
    }
}
