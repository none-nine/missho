import Foundation

/// 記録に書く文。日本語の文をそのまま目印にして、英語の Mac では言語ファイル（en.lproj/Log.strings）の文に替える。
/// 言語ファイルがないとき（日本語の Mac と、試験）は、日本語のまま
public func said(_ words: String, _ values: CVarArg...) -> String {
    let found = Bundle.main.localizedString(forKey: words, value: words, table: "Log")
    return values.isEmpty ? found : String(format: found, arguments: values)
}
