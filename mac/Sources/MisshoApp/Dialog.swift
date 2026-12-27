import AppKit
import MisshoCore

/// 確認と知らせの窓。試しに動かすときは、窓を出さずに答える
enum Dialog {
    static var show: (_ message: String, _ detail: String, _ yes: String?, _ no: String) -> Bool = { message, detail, yes, no in
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: yes ?? text("button.ok"))
        if yes != nil { alert.addButton(withTitle: no) }
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// 名前を聞きながら確かめる。名前は空でもよい。やめたら nil
    static var askName: (_ message: String, _ detail: String, _ yes: String, _ no: String, _ hint: String) -> String? = { message, detail, yes, no, hint in
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: yes)
        alert.addButton(withTitle: no)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 230, height: 24))
        field.placeholderString = hint
        let limiter = NameLimiter()
        field.delegate = limiter
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        return withExtendedLifetime(limiter) { alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil }
    }

    /// 書き出す場所を選んでもらう。やめたら nil
    static var chooseFile: (_ name: String) -> URL? = { name in
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func tell(_ message: String, _ detail: String = "") { _ = show(message, detail, nil, "") }
    static func ask(_ message: String, _ detail: String, yes: String, no: String = text("button.cancel")) -> Bool { show(message, detail, yes, no) }
}

/// 長すぎる名前を、打っている途中で止める
private final class NameLimiter: NSObject, NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, let editor = field.currentEditor() as? NSTextView,
              !editor.hasMarkedText(), editor.string.count > Receiver.nameLimit else { return } // 変換の途中は待つ
        editor.string = String(editor.string.prefix(Receiver.nameLimit))
    }
}
