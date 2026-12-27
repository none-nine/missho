package io.github.none_nine.missho

// いつ試し直し、いつ探し直し、いつあきらめるかの決まり。
// 時刻（ミリ秒）は呼ぶ側が渡す。Android の部品を使わないので、./build.sh test で単独で試験できる

/** つなぎ直しの間隔。失敗してからではなく、前の試行を始めたときから数える（時間切れまで待つ3秒が、間隔に足されないように） */
class RetryPace {
    /** 続けて失敗した回数 */
    var failures = 0
        private set
    private var beganAt = 0L
    private var hurried = false

    fun reset() {
        failures = 0
        hurried = false
    }

    /** 試し始めた */
    fun begin(now: Long) { beganAt = now }

    /** 試している途中で急ぐ用ができた。今の試行は切らず、だめだったら待たずに試す */
    fun hurry() { hurried = true }

    /** 失敗した。次に試すまで待つ時間を返す */
    fun failed(now: Long): Long {
        if (hurried) {
            reset()
            failures = 1
            return 0
        }
        val wait = WAITS[minOf(failures, WAITS.size - 1)] - (now - beganAt)
        failures++
        return maxOf(MIN_WAIT, wait) // 長くつながったあとに切れたときも、少しは待つ
    }

    companion object {
        // 画面が点いている間だけ動く。最後は10秒ごと（Mac を起こしてからつながるまで、待たせすぎないように）
        val WAITS = longArrayOf(1_000, 3_000, 10_000)
        const val MIN_WAIT = 1_000L
    }
}

/** 名前で探す間隔。Mac が寝ているだけのときに探し続けないよう、だんだん空ける */
class SearchPace {
    private var times = 0
    private var nextAt = 0L

    /** つながった・解除した・場所が変わったとき。次はすぐに探せる */
    fun reset() {
        times = 0
        nextAt = 0
    }

    /** 前に探したか */
    val again get() = times > 0

    fun isDue(now: Long) = times == 0 || now >= nextAt

    fun began(now: Long) {
        nextAt = now + WAITS[minOf(times, WAITS.size - 1)]
        times++
    }

    /** 次に探せるまでの時間 */
    fun wait(now: Long) = maxOf(0, nextAt - now)

    companion object {
        val WAITS = longArrayOf(60_000, 120_000, 300_000)
    }
}

/** 返事のないコピーを、何回まで送り直すか。Mac の側（CopyExchange の tries）とそろえる */
class Patience {
    private var stamp = 0L
    private var times = 0

    /** 返事が来なかった。もうあきらめるなら true。stamp は、同じコピーかを見分ける値 */
    fun noAnswer(stamp: Long): Boolean {
        if (stamp != this.stamp) {
            this.stamp = stamp
            times = 0
        }
        times++
        return times >= TRIES
    }

    companion object {
        const val TRIES = 3
    }
}
