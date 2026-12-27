import Foundation

/// 記録。普段のものには、日時と出来事だけを書く。コピーの中身とパスワードは渡さないこと。
///
/// 詳しい記録は、開発の間の調べもの用。スイッチのファイルがある間だけ残す。公開までに外す。
public final class Journal {
    private let file: URL
    private let detail: URL?
    private let detailSwitch: URL?
    private let limit: Int
    private let detailLimit: Int
    private let lock = NSLock() // 2つの列から書くため

    public init(file: URL, detail: URL? = nil, detailSwitch: URL? = nil, limit: Int = 1_000_000, detailLimit: Int = 5_000_000) {
        (self.file, self.detail, self.detailSwitch) = (file, detail, detailSwitch)
        (self.limit, self.detailLimit) = (limit, detailLimit)
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX") // Mac の暦や12時間表示の設定に左右されないように
        formatter.dateFormat = format
        return formatter
    }
    private let stamp = Journal.formatter("yyyy-MM-dd HH:mm:ss")
    private let detailStamp = Journal.formatter("MM-dd HH:mm:ss.SSS")

    public func log(_ message: String) {
        lock.withLock { append("\(stamp.string(from: Date())) \(message)\n", to: file, limit: limit) }
        debug("log", ["msg": message])
    }

    /// 出来事を1行残す。text（コピーの中身）は、文字数と先頭だけにする。
    /// 「共有しないで」の印つきのコピーは、text に渡さないこと。
    func debug(_ event: String, _ values: [String: Any] = [:], text: Data? = nil) {
        guard let detail, let detailSwitch, FileManager.default.fileExists(atPath: detailSwitch.path) else { return }
        var values = values
        if let text {
            let text = String(decoding: text, as: UTF8.self)
            values["len"] = text.unicodeScalars.count
            values["head"] = Self.head(text)
        }
        lock.withLock {
            values["t"] = detailStamp.string(from: Date())
            values["ev"] = event
            guard let line = try? JSONSerialization.data(withJSONObject: values, options: [.sortedKeys, .withoutEscapingSlashes])
            else { return }
            append(String(decoding: line, as: UTF8.self) + "\n", to: detail, limit: detailLimit)
        }
    }

    /// 先頭だけを返す。空白のない英数字（パスワードなど）と、数字だけのもの（カード番号など）は短くする
    static func head(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = text.range(of: #"\A(?:[!-~]+|[\d\s.,()+/:-]+)\z"#, options: .regularExpression) != nil
            && text.range(of: #"\Ahttps?://"#, options: .regularExpression) == nil
        if !secret { return String(String.UnicodeScalarView(text.unicodeScalars.prefix(20))) }
        // 6桁の確認コードのように短いものは、先頭だけでも見当がつくので出さない
        return (text.unicodeScalars.count > 6 ? String(text.prefix(3)) : "") + "***"
    }

    /// 書けなくても、受信や送信は止めない
    private func append(_ line: String, to file: URL, limit: Int) {
        let descriptor = open(file.path, O_RDWR | O_CREAT | O_APPEND, 0o600)
        guard descriptor >= 0 else { return }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try? handle.write(contentsOf: Data(line.utf8))
        guard let size = try? handle.seekToEnd(), size > UInt64(limit) else { return }
        // 大きくなったら、新しい半分だけを残す。行の途中から始まらないよう、最初の改行の次から
        guard (try? handle.seek(toOffset: size - UInt64(limit / 2))) != nil,
              let half = try? handle.readToEnd(), let newline = half.firstIndex(of: 0x0A),
              (try? handle.truncate(atOffset: 0)) != nil else { return }
        try? handle.write(contentsOf: half[(newline + 1)...])
    }
}
