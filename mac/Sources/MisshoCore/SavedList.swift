import Foundation

/// 登録したものの一覧を、1つのファイルに置く。スマホとネットワークで使う
final class SavedList<Item: Codable> {
    private let file: StoredFile
    private(set) var items: [Item] = []
    /// ファイルがまだない（壊れていて、よけたときも含む）
    let isNew: Bool

    /// ファイルが壊れていれば、名前を変えて残し、空から始める（あとから調べられるように、消さない）
    init(file: StoredFile, isValid: (Item) -> Bool = { _ in true }, onBroken: () -> Void) {
        self.file = file
        let data: Data?
        do {
            guard let found = try file.read() else {
                isNew = true
                return
            }
            data = found
        } catch {
            data = nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let read = data.flatMap({ try? decoder.decode([Item].self, from: $0) }), read.allSatisfy(isValid) {
            (items, isNew) = (read, false)
        } else {
            onBroken()
            file.setAside()
            isNew = true
        }
    }

    /// 書けたときだけ、覚えているものも変える
    func save(_ next: [Item]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try file.write(encoder.encode(next))
        items = next
    }
}
