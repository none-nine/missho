package io.github.none_nine.missho

import kotlin.system.exitProcess

private var failed = 0
private fun <T> same(name: String, found: T, wanted: T) {
    if (found == wanted) return println("OK $name")
    failed++
    println("NG $name: $found（正しくは $wanted）")
}

/** スマホの「いつ試すか」の試験。./build.sh test で動かす */
fun main() {
    // 試行のたびに3秒の時間切れまで待っても、最後は始めた時刻が10秒ごとになる
    val pace = RetryPace()
    var now = 0L
    val starts = List(6) {
        pace.begin(now)
        now.also { now += 3_000; now += pace.failed(now) }
    }
    same("時間切れを含めて10秒ごと", starts.zipWithNext { a, b -> b - a }, listOf(4_000L, 4_000, 10_000, 10_000, 10_000))
    same("続けて失敗した回数", pace.failures, 6)

    // すぐ断られるときも10秒ごと
    pace.begin(now)
    same("すぐ断られたとき", pace.failed(now + 5), 9_995L)

    // 長くつながったあとに切れても、続けざまには試さない
    pace.reset()
    pace.begin(0)
    same("長くつながったあと", pace.failed(3_600_000), 1_000L)

    // 試している途中にコピーした：今の試行は切らず、失敗したらすぐ試す。そのあとは短い間隔から
    repeat(5) { pace.begin(0); pace.failed(3_000) }
    pace.begin(0)
    pace.hurry()
    same("途中で急いだとき", pace.failed(3_000), 0L)
    pace.begin(0)
    same("急いだあと", pace.failed(5), 2_995L)
    pace.begin(0)
    pace.hurry()
    pace.reset() // つながった
    pace.begin(0)
    same("つながったら、急ぐ印は消える", pace.failed(5), 1_000L)

    // 探し直しは 1分後 → 2分後 → 以後5分ごと
    val search = SearchPace()
    same("最初はすぐ探す", search.isDue(0) && !search.again, true)
    val times = (0L..1_500_000L step 1_000).filter { t -> search.isDue(t).also { if (it) search.began(t) } }
    same("探す時刻", times, listOf(0L, 60_000, 180_000, 480_000, 780_000, 1_080_000, 1_380_000))
    same("次まで", search.wait(1_380_000), 300_000L)
    search.reset()
    same("戻したらすぐ探す", search.isDue(1_380_001) && !search.again, true)

    // 同じコピーは3回まで。新しいコピーは数え直す
    val patience = Patience()
    same("同じコピー", List(3) { patience.noAnswer(7) }, listOf(false, false, true))
    same("新しいコピー", List(3) { patience.noAnswer(8) }, listOf(false, false, true))

    println(if (failed == 0) "全部成功" else "失敗 $failed 件")
    exitProcess(if (failed == 0) 0 else 1)
}
