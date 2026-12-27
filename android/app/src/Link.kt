package io.github.none_nine.missho

import android.os.Handler
import android.os.SystemClock
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.ByteBuffer
import java.security.GeneralSecurityException
import java.util.concurrent.Executors

/**
 * Mac への1本の接続。start / stop は handler のスレッドだけで呼ぶ。
 *
 * 接続のたびに番号を進め、古い番号の接続は、あとから成功してもすぐ閉じる
 * （素早い画面のオン・オフで、画面オフのあとに接続が残らないようにするため）。
 * コピーは「受け取った」の返事（onAnswer）が来るまで、渡したとみなさない。
 * 返事がなければ接続を捨てる。つなぎ直したとき（onReady）に、呼ぶ側がもう一度読んで送る。
 */
class Link(private val handler: Handler, private val settings: Settings, private val listener: Listener) {
    interface Listener {
        /** つなぎ始めた */
        fun onConnecting()
        fun onReady()
        /** つながらなかった。times は続けて失敗した回数。このあとも自動で試し続ける */
        fun onFailed(times: Int)
        /** 相手の確認に落ちた。自動では試さない */
        fun onRefused(why: Why)
        fun onAnswer(copy: Int, result: Int)
        /** コピーの返事が来なかった。接続は捨てて、つなぎ直す */
        fun onNoAnswer(copy: Int)
        /** Mac のコピーが届いた。扱い終えたら、結果を answer に渡す */
        fun onCopy(copiedAt: Long, text: String, answer: (Int) -> Unit)
    }

    private var number = 0
    private var socket: Socket? = null
    private val pace = RetryPace()
    private var startedAt = 0L
    private val retry = Runnable { connect() }
    private var target: InetSocketAddress? = null
    private var secure: Secure? = null // 相手の確認が済んで、使える接続
    private var waitingRetry = false
    private var copyNumber = 0
    private var unanswered = 0 // 返事を待っているコピーの番号（なければ 0）
    private val writer = Executors.newSingleThreadExecutor()
    private val answerTimeout = Runnable {
        val copy = unanswered
        drop("コピーの返事がない")
        listener.onNoAnswer(copy)
    }

    /** 今の接続で Mac から伝えられた設定。まだなら null */
    var rules: Rules? = null
        private set

    /** コピーを送れる。大きさなどの設定が届くまでは送らない */
    val ready get() = secure != null && rules != null

    /** triggeredAt は、つなぐきっかけが起きた時刻（かかった時間を測るため） */
    fun start(address: InetSocketAddress, triggeredAt: Long) {
        if (target == address) return // もうつないでいるか、つなぎ直しの途中
        stop(Why.CHANGED)
        target = address
        pace.reset()
        startedAt = triggeredAt
        connect()
    }

    fun stop(why: Why) {
        if (target == null) return
        if (ready) AppLog.add(Event.DISCONNECTED, why)
        target = null
        number++
        handler.removeCallbacks(retry)
        forgetConnection()
        val old = socket
        socket = null
        if (old != null) Thread { old.closeQuietly() }.start()
        AppLog.trace("切る（$why）")
    }

    private fun forgetConnection() {
        secure = null
        rules = null
        waitingRetry = false
        unanswered = 0
        handler.removeCallbacks(answerTimeout)
    }

    /** つなぎ直しを待っているなら、待たずにすぐ試す。試している途中なら、だめだったときにすぐ試す */
    fun hurry() {
        if (target == null || secure != null) return
        if (!waitingRetry) return pace.hurry()
        handler.removeCallbacks(retry)
        pace.reset()
        startedAt = SystemClock.elapsedRealtime()
        connect()
    }

    /** コピーを送り、その番号を返す。onReady のあとにだけ呼ぶ */
    fun sendCopy(data: ByteArray, copiedAt: Long): Int {
        val connection = secure ?: return 0
        val mine = ++copyNumber
        unanswered = mine
        writer.execute {
            val age = (SystemClock.elapsedRealtime() - copiedAt).coerceIn(0, MAX_AGE)
            val head = ByteBuffer.allocate(8).putInt(mine).putInt(age.toInt()).array()
            try {
                connection.send(Secure.COPY, head + data)
                handler.post { if (mine == unanswered) waitAnswer(ANSWER_TIMEOUT) } // 返事を待つ時間は、送り終えてから数える
            } catch (_: IOException) {
                // 読む側のスレッドも切れたことに気づくので、後始末はそちらに任せる
            }
        }
        waitAnswer(SEND_TIMEOUT)
        return mine
    }

    private fun waitAnswer(time: Long) {
        handler.removeCallbacks(answerTimeout)
        handler.postDelayed(answerTimeout, time)
    }

    /** Mac のコピーを受け取った結果を返す。返さないと、Mac は接続を切って渡し直す */
    private fun copied(mine: Int, copy: Int, copiedAt: Long, text: String) {
        if (mine != number) return
        listener.onCopy(copiedAt, text) { result ->
            if (mine == number) { // つなぎ直したあとの番号と、取り違えないように
                write(Secure.RECEIVED, ByteBuffer.allocate(5).putInt(copy).put(result.toByte()).array())
            }
        }
    }

    private fun ruled(mine: Int, message: ByteArray) {
        if (mine != number || secure == null) return
        val first = rules == null
        rules = (rules ?: Rules()).with(message)
        AppLog.trace("Mac の設定（有効時間 ${rules!!.lifetime / 1000}秒、最大 ${rules!!.maxBytes / 1000}KB）")
        if (!first) return
        write(Secure.REQUEST) // Mac はこれを受け取ってから、コピーを渡し始める
        listener.onReady()
    }

    private fun write(kind: Int, payload: ByteArray = ByteArray(0)) {
        val connection = secure ?: return
        writer.execute {
            try {
                connection.send(kind, payload)
            } catch (_: IOException) {
                // 後始末は、読む側のスレッドに任せる
            }
        }
    }

    private fun answered(mine: Int, payload: ByteArray) {
        if (mine != number || payload.size != 5) return
        val copy = ByteBuffer.wrap(payload).getInt()
        if (copy == unanswered) {
            unanswered = 0
            handler.removeCallbacks(answerTimeout)
        }
        listener.onAnswer(copy, payload[4].toInt())
    }

    /** 使えなくなった接続を捨てる。読む側のスレッドが気づいて ended を呼ぶ */
    private fun drop(reason: String) {
        AppLog.trace(reason)
        val old = socket ?: return
        Thread { old.closeQuietly() }.start()
    }

    private fun connect() {
        waitingRetry = false
        val address = target ?: return
        val pinned = settings.macCert ?: return
        val phone = settings.phoneNumber()
        val mine = ++number
        val s = Socket()
        socket = s
        pace.begin(SystemClock.elapsedRealtime())
        listener.onConnecting()
        Thread({ run(s, address, phone, pinned, mine) }, "link-$mine").start()
    }

    private fun run(s: Socket, address: InetSocketAddress, phone: ByteArray, pinned: ByteArray, mine: Int) {
        var refused: RefusedException? = null
        val reason = try {
            s.connect(address, CONNECT_TIMEOUT)
            s.tcpNoDelay = true
            s.soTimeout = CONNECT_TIMEOUT // 最初のやりとりは早く済むはず
            val key = settings.key() ?: throw RefusedException(Why.NOT_REGISTERED)
            val secure = Secure(s, key, phone, pinned)
            secure.confirm()
            handler.post { connected(mine, secure) }
            talk(secure, mine)
        } catch (e: RefusedException) {
            refused = e
            ""
        } catch (e: IOException) {
            e.javaClass.simpleName // メッセージには IP が入るので、種類だけ残す
        } catch (e: GeneralSecurityException) {
            "鍵 ${e.javaClass.simpleName}" // 保管庫が一時的に使えない
        } catch (e: RuntimeException) {
            "想定外 ${e.javaClass.simpleName}" // 保管庫は、こちらの種類の失敗も出す（ProviderException など）。アプリごと落とさない
        } finally {
            s.closeQuietly()
        }
        handler.post { refused?.let { refused(mine, it) } ?: ended(mine, reason) }
    }

    /** 切れるまで読み続ける。しばらく何も来なければ生存確認を送り、返事がなければ切れたとみなす */
    private fun talk(secure: Secure, mine: Int): String {
        while (true) {
            var frame = secure.receiveOrNull(PING_INTERVAL, MAX_FRAME)
            if (frame == null) {
                secure.send(Secure.PING)
                frame = secure.receiveOrNull(PONG_TIMEOUT, MAX_FRAME) ?: return "返事がない"
            }
            val (kind, payload) = frame
            when (kind) {
                Secure.RECEIVED -> handler.post { answered(mine, payload) }
                Secure.RULES -> handler.post { ruled(mine, payload) }
                Secure.COPY -> {
                    if (payload.size <= Secure.COPY_HEAD) throw IOException("中身が空")
                    val head = ByteBuffer.wrap(payload)
                    val copy = head.getInt()
                    val age = head.getInt().toLong() and 0xffffffffL
                    val copiedAt = SystemClock.elapsedRealtime() - age
                    val text = String(payload, Secure.COPY_HEAD, payload.size - Secure.COPY_HEAD)
                    handler.post { copied(mine, copy, copiedAt, text) }
                }
            }
        }
    }

    private fun connected(mine: Int, connection: Secure) {
        if (mine != number) return // もう古い。閉じるのは stop が済ませている
        secure = connection
        pace.reset()
        AppLog.trace("つながった #$mine（きっかけから ${SystemClock.elapsedRealtime() - startedAt}ms）")
    }

    /** 設定を直すまでつながらないので、繰り返さない（次の解除か、設定の変更で1回だけ試す） */
    private fun refused(mine: Int, why: RefusedException) {
        if (mine != number || target == null) return
        forgetConnection()
        AppLog.trace("断った #$mine")
        AppLog.add(Event.REFUSED, why.why)
        listener.onRefused(why.why) // この中で宛先が変わることがあるので、最後に呼ぶ
    }

    private fun ended(mine: Int, reason: String) {
        if (mine != number || target == null) return
        if (ready) AppLog.add(Event.DISCONNECTED, Why.LOST)
        forgetConnection()
        val wait = pace.failed(SystemClock.elapsedRealtime())
        AppLog.trace("切れた #$mine（$reason）。${wait}ms 後に試す")
        waitingRetry = true
        startedAt = SystemClock.elapsedRealtime() + wait
        handler.postDelayed(retry, wait)
        listener.onFailed(pace.failures) // この中で宛先が変わることがあるので、最後に呼ぶ
    }

    private fun Socket.closeQuietly() = try { close() } catch (_: IOException) {}

    companion object {
        const val CONNECT_TIMEOUT = 3_000
        const val PING_INTERVAL = 30_000
        const val PONG_TIMEOUT = 10_000
        const val ANSWER_TIMEOUT = 10_000L // Mac の側（CopyExchange の answer）とそろえる
        const val SEND_TIMEOUT = 30_000L // 大きな文章を遅い Wi-Fi で送り終えるまで
        const val MAX_FRAME = Secure.COPY_HEAD + Rules.MAX_BYTES
        const val MAX_AGE = Int.MAX_VALUE.toLong()
    }
}
