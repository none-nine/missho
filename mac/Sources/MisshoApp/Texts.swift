import Foundation

/// 画面の文を、言語ファイル（Resources/言語.lproj/Localizable.strings）から取り出す
func text(_ key: String, _ values: CVarArg...) -> String {
    String(format: Bundle.main.localizedString(forKey: key, value: nil, table: nil), arguments: values)
}
