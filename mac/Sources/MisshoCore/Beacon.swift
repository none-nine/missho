import dnssd
import Foundation

/// 名前の公開を頼む窓口。試験では代わりのものを使う
public protocol Announcer: AnyObject {
    /// その接続（en1 など）だけで公開を始める。あとでだめになったら onFailure を呼ぶ。
    /// 始められなければ、その番号を投げる
    func open(interface: String, port: UInt16, queue: DispatchQueue, onFailure: @escaping (Int32) -> Void) throws -> Announcement
}

public protocol Announcement: AnyObject {
    func close()
}

public struct AnnounceError: Error {
    public let code: Int32
    public init(code: Int32) { self.code = code }
}

/// macOS 標準の仕組み（Bonjour）
public final class SystemAnnouncer: Announcer {
    private let name: String
    private let type: String

    /// 名前には、端末名や番号を載せない
    public init(name: String = "Missho", type: String = "_missho._tcp") {
        (self.name, self.type) = (name, type)
    }

    private final class Service: Announcement {
        var reference: DNSServiceRef?
        let onFailure: (Int32) -> Void
        init(onFailure: @escaping (Int32) -> Void) { self.onFailure = onFailure }
        func close() {
            if let reference { DNSServiceRefDeallocate(reference) } // このあと、知らせは来ない
            reference = nil
        }
        deinit { close() }
    }

    public func open(interface: String, port: UInt16, queue: DispatchQueue,
                     onFailure: @escaping (Int32) -> Void) throws -> Announcement {
        let service = Service(onFailure: onFailure)
        let answer: DNSServiceRegisterReply = { _, _, error, _, _, _, context in
            guard error != 0, let context else { return }
            Unmanaged<Service>.fromOpaque(context).takeUnretainedValue().onFailure(error)
        }
        var error = DNSServiceRegister(&service.reference, 0, if_nametoindex(interface), name, type, nil, nil,
                                       port.bigEndian, 0, nil, answer, Unmanaged.passUnretained(service).toOpaque())
        if error == 0, let reference = service.reference {
            error = DNSServiceSetDispatchQueue(reference, queue)
        }
        guard error == 0 else { throw AnnounceError(code: error) }
        return service
    }
}

/// IP が変わってもスマホが見つけられるよう、自宅のネットワークの中だけで名前を公開する。
///
/// 眠る前にはやめる。公開したまま眠ると、Apple TV などが代わりに返事をして、スマホが
/// つなぎに来るたびに Mac を起こすことがある。
final class Beacon {
    var log: (String) -> Void = { _ in }
    var onChange: (Int) -> Void = { _ in }

    private let announcer: Announcer
    private let port: UInt16
    private let queue: DispatchQueue
    private var shown: [String: Announcement] = [:]
    private var failed: Int32? // 同じ失敗を何度も記録しないため

    init(announcer: Announcer, port: UInt16, queue: DispatchQueue) {
        (self.announcer, self.port, self.queue) = (announcer, port, queue)
    }

    /// 公開する接続を names にそろえる。だめだったものは、次に呼ばれたときにやり直す
    func show(on names: Set<String>) {
        let before = Set(shown.keys)
        for name in before.subtracting(names) { shown.removeValue(forKey: name)?.close() }
        for name in names.subtracting(before) {
            do {
                shown[name] = try announcer.open(interface: name, port: port, queue: queue) { [weak self] code in
                    guard let self else { return }
                    self.shown.removeValue(forKey: name)?.close()
                    self.note(code)
                    self.onChange(self.shown.count)
                }
            } catch {
                note((error as? AnnounceError)?.code ?? -1)
            }
        }
        if Set(shown.keys) != before { onChange(shown.count) }
    }

    private func note(_ code: Int32) {
        guard failed != code else { return }
        failed = code
        log(said("Macの名前を公開できません(スマホは今のIPでつながります): %d", Int(code)))
    }
}
