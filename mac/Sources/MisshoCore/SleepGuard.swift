import CoreGraphics
import Foundation

/// 寝ている間は止まる時計（秒）
func uptimeSeconds() -> Double {
    Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9
}

/// 画面が消えているか。裏で起きている間（DarkWake）も消えている
func isDisplayAsleep() -> Bool {
    CGDisplayIsAsleep(CGMainDisplayID()) == 1 // 画面がないと別の値が返る
}

/// 眠る知らせのあと、起きるまでスマホをつながせない。
///
/// 起きた知らせが来なくても、画面がついている時間が limit 秒になったら元に戻す。
/// 寝ている間と、画面を消したまま裏で起きている間は数えない。
struct SleepGuard {
    var limit = 60.0
    var isDisplayAsleep: () -> Bool
    /// 寝ている間は止まる時計
    var now: () -> Double
    private var until: Double? // nil なら起きている

    init(limit: Double = 60, isDisplayAsleep: @escaping () -> Bool, now: @escaping () -> Double) {
        (self.limit, self.isDisplayAsleep, self.now) = (limit, isDisplayAsleep, now)
    }

    mutating func sleep() { until = now() + limit }
    mutating func wake() { until = nil }

    mutating func isAsleep() -> Bool {
        guard let until else { return false }
        if isDisplayAsleep() {
            self.until = now() + limit // 画面がついてから数え直す
        } else if now() >= until {
            self.until = nil
        }
        return self.until != nil
    }
}
