import AppKit

/// 数を入れる欄。範囲の外や数でないものは受け付けず、前の値に戻して知らせる
final class NumberField: NSObject, NSTextFieldDelegate {
    let view: NSView
    private let field = NSTextField(string: "")
    private let problem: NSTextField
    private let range: ClosedRange<Int>
    private let get: () -> Int
    private let set: (Int) -> Void

    init(_ range: ClosedRange<Int>, name: String, unit: String, get: @escaping () -> Int, set: @escaping (Int) -> Void) {
        (self.range, self.get, self.set) = (range, get, set)
        problem = Parts.notice(text("settings.range", range.lowerBound, range.upperBound))
        field.alignment = .right
        field.widthAnchor.constraint(equalToConstant: 64).isActive = true
        field.setAccessibilityLabel(text(name))
        let column = Parts.column([Parts.row([field, Parts.label(text(unit))]), problem])
        column.spacing = 5
        problem.isHidden = true
        view = column
        super.init()
        field.delegate = self
    }

    /// 入力中は、書き換えない
    func update() { if field.currentEditor() == nil { field.stringValue = String(get()) } }

    func controlTextDidChange(_ notification: Notification) { problem.isHidden = true }

    /// 入力中のものとエラーを消し、今の値を見せる
    func clear() {
        field.abortEditing()
        problem.isHidden = true
        update()
    }

    /// Enter・欄の外を押したとき・ほかの欄へ移ったとき・窓を閉じたとき
    func controlTextDidEndEditing(_ notification: Notification) { commit(field.stringValue) }

    func commit(_ words: String) {
        // 日本語入力のままの「１２」も受け付ける
        let half = words.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? words
        let value = Int(half.trimmingCharacters(in: .whitespaces))
        let isRight = value.map(range.contains) ?? false
        problem.isHidden = isRight
        if let value, isRight, value != get() { set(value) }
        field.stringValue = String(get())
        (field.window?.delegate as? Panel)?.refresh()
    }
}
