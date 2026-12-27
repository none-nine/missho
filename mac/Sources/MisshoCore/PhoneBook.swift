import Foundation

/// 登録済みのスマホ。鍵は外へ見せない
public struct RegisteredPhone: Equatable {
    /// スマホの番号（アプリが作った、でたらめな値）
    public let number: Data
    /// 機種名
    public let name: String
    public let added: Date
}

/// 登録済みのスマホと、その鍵。1つのファイルに置く。LinkServer の列の上だけで使う
final class PhoneBook {
    private struct Entry: Codable {
        let number: Data
        let name: String
        let key: Data
        let added: Date
    }

    private let list: SavedList<Entry>
    private var entries: [Entry] { list.items }

    init(file: StoredFile, log: (String) -> Void) {
        list = SavedList(file: file, isValid: { $0.key.count == Wire.keySize && $0.number.count == Wire.phoneNumberSize },
                         onBroken: { log(said("登録済みのスマホの記録を読めません。スマホの登録をやり直してください")) })
    }

    var phones: [RegisteredPhone] {
        entries.map { RegisteredPhone(number: $0.number, name: $0.name, added: $0.added) }
    }

    func key(for number: Data) -> LinkKey? {
        entries.first { $0.number == number }.map { LinkKey($0.key) }
    }

    struct Full: Error {}

    /// 加える。同じスマホなら、鍵と名前を入れ替える
    func add(_ number: Data, name: String, key: Data) throws {
        let entry = Entry(number: Data(number), name: name, key: key, added: Date())
        var next = entries
        if let index = next.firstIndex(where: { $0.number == number }) { next[index] = entry } else {
            guard next.count < Receiver.phonesLimit else { throw Full() }
            next.append(entry)
        }
        try list.save(next)
    }

    func remove(_ number: Data) throws { try list.save(entries.filter { $0.number != number }) }
}
