import AppKit

/// クリップボード。試験では代わりのものを使い、本物には触れない。
/// macOS の不調で読み書きが止まることがあるので、必ず CopyClock の列の上だけで呼ぶ。
public protocol Clipboard: AnyObject {
    /// 中身が変わるたびに増える番号。中身を読まずに取れるので、こまめに見ても軽い
    var changeCount: Int { get }
    /// パスワード管理アプリなどの「共有しないで」の印が付いているか
    var isConcealed: Bool { get }
    /// 文字の中身（UTF-8）。文字が入っていなければ空、読めなければ nil
    func read() -> Data?
    func write(_ text: Data) -> Bool
    /// 利用者が、このアプリの読み取りを macOS の設定で拒否しているか
    var isDenied: Bool { get }
}

extension Clipboard {
    public var isDenied: Bool { false }
}

public final class SystemClipboard: Clipboard {
    private static let concealed = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"]
        .map { NSPasteboard.PasteboardType($0) }
    private let board: NSPasteboard

    public init(_ board: NSPasteboard = .general) {
        self.board = board
    }

    public var changeCount: Int { board.changeCount }

    public var isConcealed: Bool {
        autoreleasepool { board.types?.contains(where: Self.concealed.contains) ?? false }
    }

    /// この設定があるのは macOS 15.4 から
    public var isDenied: Bool {
        if #available(macOS 15.4, *) { return board.accessBehavior == .alwaysDeny }
        return false
    }

    public func read() -> Data? {
        autoreleasepool {
            guard board.types?.contains(.string) == true else { return Data() }
            // string で読むと、先頭の見えない印（BOM）が消える。書いたものと比べられるよう、元のまま読む
            return board.data(forType: .string)
        }
    }

    public func write(_ text: Data) -> Bool {
        autoreleasepool {
            board.clearContents()
            return board.setData(text, forType: .string)
        }
    }
}
