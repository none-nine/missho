import Darwin
import Foundation
import SystemConfiguration

/// Mac の有線 LAN・Wi-Fi（en0、en1 など）の1つ
public struct Interface: Equatable {
    public let name: String
    public let address: UInt32 // 大きい桁から並べた数
    public let mask: UInt32

    public init(name: String, address: UInt32, mask: UInt32) {
        (self.name, self.address, self.mask) = (name, address, mask)
    }

    func contains(_ other: UInt32) -> Bool { other & mask == address & mask }
}

/// 今つながっているルーター
public struct Router: Equatable {
    /// MAC アドレス。同じ場所かを見分けるのに使う
    public let mac: String
    /// 画面に出すだけで、見分けるのには使わない（どの家でも同じ値のことが多い）
    public let address: UInt32

    public init(mac: String, address: UInt32) { (self.mac, self.address) = (mac, address) }
}

/// IP を「192.0.2.1」の形にする
func dotted(_ address: UInt32) -> String {
    [24, 16, 8, 0].map { String(address >> $0 & 0xFF) }.joined(separator: ".")
}

/// ネットワークの様子を調べるもの。試験では代わりのものを使う
public protocol NetworkProbe {
    func interfaces() -> [Interface]
    /// その接続のルーター。わからなければ nil
    func router(of interface: Interface) -> Router?
    func isWiFi(_ interface: Interface) -> Bool
}

/// macOS から直接読む。コマンドを起動しないので、こまめに調べても軽い
public struct SystemNetwork: NetworkProbe {
    public init() {}

    /// VPN や仮想マシンの接続は名前が違う（utun、bridge など）ので含まれない
    public func interfaces() -> [Interface] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        return sequence(first: first, next: { $0?.pointee.ifa_next }).compactMap { item in
            guard let item = item?.pointee, let address = item.ifa_addr, let mask = item.ifa_netmask,
                  address.pointee.sa_family == UInt8(AF_INET) else { return nil }
            let name = String(cString: item.ifa_name)
            let found = Interface(name: name, address: Self.ipv4(address), mask: Self.ipv4(mask))
            guard name.hasPrefix("en"), Int(name.dropFirst(2)) != nil, Self.isPrivate(found.address) else { return nil }
            return found
        }
    }

    private static func ipv4(_ address: UnsafeMutablePointer<sockaddr>) -> UInt32 {
        address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
    }

    /// 家庭や会社の中だけで使う IP か
    static func isPrivate(_ address: UInt32) -> Bool {
        address >> 24 == 10 || address >> 20 == 0xAC1 || address >> 16 == 0xC0A8
    }

    public func isWiFi(_ interface: Interface) -> Bool {
        let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
        return all.contains {
            SCNetworkInterfaceGetBSDName($0) as String? == interface.name
                && SCNetworkInterfaceGetInterfaceType($0) == kSCNetworkInterfaceTypeIEEE80211
        }
    }

    public func router(of interface: Interface) -> Router? {
        let index = if_nametoindex(interface.name)
        guard index != 0 else { return nil }
        // 宛先が決まっていないときに渡す相手（0.0.0.0 の行）が、ルーター
        let router = Self.routes(RTF_GATEWAY).first { $0.index == index && $0.destination == 0 && $0.gatewayIP != nil }
        guard let address = router?.gatewayIP else { return nil }
        let mac = Self.routes(RTF_LLINFO).first { $0.index == index && $0.destination == address }?.gatewayMAC
        return mac.map { Router(mac: $0, address: address) }
    }

    private struct Route {
        let index: UInt32
        let destination: UInt32
        var gatewayIP: UInt32?
        var gatewayMAC: String?
    }

    /// macOS が持つ「どこへ送るか」の表のうち、flag の付いた行
    private static func routes(_ flag: Int32) -> [Route] {
        var query = [CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_FLAGS, flag]
        var size = 0
        guard sysctl(&query, UInt32(query.count), nil, &size, nil, 0) == 0, size > 0 else { return [] }
        size += size / 4 + 1024 // 数えてから読むまでに増えることがある
        var table = [UInt8](repeating: 0, count: size)
        guard sysctl(&query, UInt32(query.count), &table, &size, nil, 0) == 0 else { return [] }

        var found: [Route] = []
        var start = 0
        let headSize = MemoryLayout<rt_msghdr>.size
        while start + headSize <= size {
            let head = table.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: start, as: rt_msghdr.self) }
            let end = start + Int(head.rtm_msglen)
            guard Int(head.rtm_msglen) >= headSize, end <= size else { break }
            if let route = route(head, table[(start + headSize)..<end]) { found.append(route) }
            start = end
        }
        return found
    }

    /// 1行には、宛先・渡す相手の順でアドレスが並ぶ
    private static func route(_ head: rt_msghdr, _ rest: ArraySlice<UInt8>) -> Route? {
        guard head.rtm_addrs & RTA_DST != 0, head.rtm_addrs & RTA_GATEWAY != 0,
              let destination = rest.first.map(Int.init) else { return nil }
        let step = destination == 0 ? 4 : (destination + 3) & ~3
        let gateway = Array(rest.dropFirst(step))
        guard gateway.count >= 8, Int(gateway[0]) <= gateway.count else { return nil }
        func number(_ bytes: ArraySlice<UInt8>) -> UInt32 { bytes.reduce(0) { $0 << 8 | UInt32($1) } }
        var route = Route(index: UInt32(head.rtm_index),
                          destination: destination >= 8 ? number(rest.dropFirst(4).prefix(4)) : 0)
        if gateway[1] == UInt8(AF_INET) {
            route.gatewayIP = number(gateway[4..<8])
        } else if gateway[1] == UInt8(AF_LINK) {
            // sockaddr_dl: 5番目が名前の長さ、6番目が MAC の長さ、8番目から名前・MAC の順に並ぶ
            let from = 8 + Int(gateway[5])
            if gateway[6] == 6, from + 6 <= gateway.count {
                route.gatewayMAC = gateway[from..<(from + 6)].map { String(format: "%02x", $0) }.joined(separator: ":")
            }
        }
        return route
    }
}
