import ServiceManagement

/// 「ログイン時に起動」。macOS 標準のログイン項目を使う
protocol LoginItem {
    var isOn: Bool { get }
    /// 登録したが、システム設定で利用者が許可するまで動かない
    var needsApproval: Bool { get }
    func set(_ on: Bool) throws
}

struct SystemLoginItem: LoginItem {
    private let service = SMAppService.mainApp
    var isOn: Bool { service.status == .enabled || needsApproval }
    var needsApproval: Bool { service.status == .requiresApproval }
    func set(_ on: Bool) throws { on ? try service.register() : try service.unregister() }
}
