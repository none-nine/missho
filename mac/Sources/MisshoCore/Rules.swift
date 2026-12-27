import Foundation

/// Mac が決めて、つながったスマホに伝える設定。スマホは保存しない
public struct Rules: Equatable {
    public static let lifetimeRange = 0.0...86_400
    public static let sizeRange = 100_000...Wire.copyLimit

    /// コピーしてから、渡してよい時間（秒）。0 は無制限
    public var lifetime: Double { didSet { lifetime = Self.lifetimeRange.clamp(lifetime) } }
    /// 1回に渡せる大きさ（バイト）
    public var maxBytes: Int { didSet { maxBytes = Self.sizeRange.clamp(maxBytes) } }

    public init(lifetime: Double = 120, maxBytes: Int = 1_000_000) {
        self.lifetime = Self.lifetimeRange.clamp(lifetime)
        self.maxBytes = Self.sizeRange.clamp(maxBytes)
    }

    /// 「名前と値」の組で伝える。スマホは、知らない名前を読み飛ばす（片方だけ新しくなっても困らないように）
    var message: Data {
        Data(#"{"lifetime_ms":\#(Int(lifetime * 1000)),"max_bytes":\#(maxBytes)}"#.utf8)
    }
}

private extension ClosedRange {
    func clamp(_ value: Bound) -> Bound { Swift.min(Swift.max(value, lowerBound), upperBound) }
}
