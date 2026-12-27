import AppKit
import MisshoCore

/// ファイルの場所と、macOS とのつなぎ目。試しに動かすときだけ、別のものに替える
struct Place {
    var files: Receiver.Files
    var log: URL
    var detail: URL
    var detailSwitch: URL
    var options = Receiver.Options()
    var parts = Receiver.Parts()
    var defaults = UserDefaults.standard
    var pasteboard = NSPasteboard.general
    var loginItem: LoginItem = SystemLoginItem()
    /// macOS の設定を開く
    var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// 本人確認。文は、これからする操作の名前
    var confirm: (_ reason: String, _ done: @escaping (Bool) -> Void) -> Void = Identity.confirm

    /// 前の版の証明書とルーターの記録は、初めて動くときに引き継ぐ
    static var standard: Place {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let support = home.appendingPathComponent("Library/Application Support")
        var files = Receiver.Files(folder: support.appendingPathComponent("Missho"))
        files.oldCertificate = home.appendingPathComponent(".missho_receiver_cert")
        files.oldHome = home.appendingPathComponent(".missho_receiver_home")
        return Place(files: files,
                     log: home.appendingPathComponent("Library/Logs/MisshoReceiver.log"),
                     detail: home.appendingPathComponent("Library/Logs/MisshoReceiver.debug.jsonl"),
                     detailSwitch: support.appendingPathComponent("MisshoReceiver/debug"))
    }

    var isDebugging: Bool { FileManager.default.fileExists(atPath: detailSwitch.path) }
}
