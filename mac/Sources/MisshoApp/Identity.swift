import AppKit
import LocalAuthentication

/// 本人確認。Touch ID か、Mac のログインパスワードを macOS が聞く（このアプリはパスワードに触れない）
enum Identity {
    static func confirm(_ reason: String, _ done: @escaping (Bool) -> Void) {
        let context = LAContext()
        var problem: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &problem) else {
            // ログインパスワードのない Mac では、確かめようがない。設定を変えられなくなるので、通す
            let hasNoPassword = problem?.code == LAError.passcodeNotSet.rawValue
            if !hasNoPassword { Dialog.tell(text("settings.protect.failed"), problem?.localizedDescription ?? "") }
            return done(hasNoPassword)
        }
        NSApp.activate(ignoringOtherApps: true)
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { isRight, error in
            DispatchQueue.main.async {
                _ = context // 終わるまで持っておく
                let isCancelled = [.userCancel, .systemCancel, .appCancel].contains((error as? LAError)?.code)
                if !isRight, !isCancelled { Dialog.tell(text("settings.protect.failed"), error?.localizedDescription ?? "") }
                done(isRight)
            }
        }
    }
}
