package io.github.none_nine.missho

import android.accessibilityservice.AccessibilityService
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.view.accessibility.AccessibilityEvent
import java.net.Inet4Address
import java.net.InetSocketAddress

/**
 * つなぐかどうかと、コピーを送るかどうかを決める。
 *
 * 「解除された」という合図だけに頼ると、ロック前の再点灯・ロックなし・あとから Wi-Fi が
 * つながった場合を取りこぼす。合図は見直すきっかけにだけ使い、毎回そのときの状態で決める。
 */
class LinkService : AccessibilityService(), Link.Listener {
    private val handler = Handler(Looper.getMainLooper())
    private lateinit var settings: Settings
    private lateinit var link: Link
    private lateinit var network: ConnectivityManager
    private lateinit var finder: Finder
    private val searchPace = SearchPace()
    private val searchAgain = Runnable { checkAgain() }
    private val candidates = ArrayDeque<InetSocketAddress>() // 見つかったが、まだ試していない接続先
    private val seen = mutableSetOf<InetSocketAddress>()
    private var trying: InetSocketAddress? = null // 試している候補。確認に合格するまで、覚えない
    private var newPlace: Network? = null // Mac の接続先を知らない Wi-Fi
    private var searches = 0 // そこで探した回数
    private var wifi: LinkProperties? = null
    private var wifiNetwork: Network? = null
    private var watchingWifi = false
    private var watchingSince = 0L
    private var ready = false
    private lateinit var reader: ClipReader

    // まだ Mac に渡していないコピーがあるか。中身は持たず、送るときにクリップボードを読み直す
    private var pending = false
    private var sending = 0 // 返事を待っているコピーの番号
    private var sendingLength = 0
    private var sendingStamp = 0L
    private var reading = false // 送るためにクリップボードを読んでいる途中
    private var lastPut = -PUT_INTERVAL // Mac のコピーを最後に入れた時刻
    private val patience = Patience()
    private var again = false // 返事を待つ間に、次の合図が来た

    private val recheck = Runnable { review("見直し") }

    private val screen = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                Intent.ACTION_SCREEN_ON -> {
                    review("画面オン")
                    // 点いた直後は、ロックがまだかかっていないと答えることがある
                    handler.postDelayed(recheck, RECHECK_DELAY)
                }
                Intent.ACTION_USER_PRESENT -> review("解除")
                Intent.ACTION_SCREEN_OFF -> {
                    handler.removeCallbacks(recheck)
                    review("画面オフ")
                }
            }
        }
    }

    private val wifiWatcher = object : ConnectivityManager.NetworkCallback() {
        override fun onLinkPropertiesChanged(n: Network, properties: LinkProperties) {
            if (n != wifiNetwork) { // 場所が変わったら、前の場所の候補は捨て、また探す
                stopSearch()
                searchPace.reset()
                if (status == Status.NO_ANSWER) status = Status.CONNECTING
            }
            wifiNetwork = n
            wifi = properties
            review("Wi-Fi")
        }

        override fun onLost(n: Network) {
            if (n != wifiNetwork) return // 乗り換えで、古いほうがあとから消えることがある
            wifi = null
            review("Wi-Fi なし")
        }
    }

    override fun onServiceConnected() {
        AppLog.open(this)
        AppLog.add(Event.ACCESS_ON)
        settings = Settings(this)
        link = Link(handler, settings, this)
        reader = ClipReader(this, handler, ::copied)
        network = getSystemService(ConnectivityManager::class.java)
        finder = Finder(this, handler)
        registerReceiver(screen, IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_USER_PRESENT)
            addAction(Intent.ACTION_SCREEN_OFF)
        })
        ready = true
        current = this
        review("サービス開始")
        changed()
    }

    private fun screenOn() = getSystemService(PowerManager::class.java).isInteractive
    private fun locked() = getSystemService(KeyguardManager::class.java).isKeyguardLocked
    private fun usable() = screenOn() && !locked()

    /** 今の状態を見て、つなぐか切るかを決める。メインスレッドで呼ぶ */
    fun review(trigger: String) {
        val now = SystemClock.elapsedRealtime()
        val screenOn = screenOn()
        val locked = locked()
        val active = settings.enabled && settings.macName != null && screenOn
        watchWifi(active) // 画面オフの間は、Wi-Fi の知らせでも起こされないようにする
        if (!active || locked) searchPace.reset()
        val mac = trying ?: nearby().firstOrNull()
        val problem = when {
            !settings.enabled -> Why.SHARE_OFF
            !screenOn -> Why.SCREEN_OFF
            locked -> Why.LOCKED
            settings.macName == null -> Why.UNREGISTERED
            wifi == null -> Why.NO_WIFI
            mac == null -> Why.ELSEWHERE
            else -> null
        }
        // 同じ知らせが続けて来るので、判断が変わったときだけ残す
        if (problem != last || first) AppLog.trace("$trigger → ${problem ?: "つなぐ"}")
        first = false
        last = problem
        if (problem == null) return link.start(mac!!, now)
        if (problem != Why.ELSEWHERE) stopSearch()
        link.stop(problem)
        when (problem) {
            Why.ELSEWHERE -> {
                search()
                status = if (finder.searching) Status.SEARCHING else Status.AWAY
            }
            Why.NO_WIFI -> {
                // 見張り始めた直後は、つながっていても、まだ知らせが来ていない
                val early = now - watchingSince < WIFI_WAIT
                if (early) handler.postDelayed(recheck, RECHECK_DELAY)
                status = if (early) Status.CONNECTING else Status.AWAY
            }
            else -> status = Status.CONNECTING
        }
    }

    /** 今の Wi-Fi の中にある、覚えた接続先 */
    private fun nearby() = if (wifi == null) emptyList() else settings.places().filter { sameRange(it.address as Inet4Address) }

    /** アプリの画面を開いた。待たずに、つなぎ直しや探し直しをする */
    fun opened() {
        searchPace.reset()
        searches = 0
        if (status in REFUSED) {
            status = Status.CONNECTING
            stopSearch()
            link.stop(Why.CHANGED)
        }
        link.hurry()
        review("画面を開いた")
    }

    // ---- 名前で探す ----

    override fun onConnecting() {
        // 応答がないときの試し直しや、見つけた候補を試す間は、表示を変えない
        if (status != Status.NO_ANSWER && status != Status.SEARCHING && status != Status.UNVERIFIED) status = Status.CONNECTING
    }

    override fun onFailed(times: Int) {
        if (trying != null) return tryNext()
        if (times < FAILURES_BEFORE_SEARCH) return
        AppLog.add(Event.NO_ANSWER)
        status = Status.NO_ANSWER
        search()
    }

    override fun onRefused(why: Why) {
        when (why) {
            Why.NOT_REGISTERED -> { // 証明書は確かめたあとなので、本物の Mac の答え
                settings.forgetMac()
                AppLog.add(Event.UNREGISTERED, Why.BY_MAC)
                stopSearch()
                review("登録が外れた")
                changed()
            }
            Why.UPDATE_MAC, Why.UPDATE_PHONE -> { // これも本物の Mac の答え。ほかを探しても同じ
                finder.stop()
                candidates.clear()
                status = if (why == Why.UPDATE_MAC) Status.UPDATE_MAC else Status.UPDATE_PHONE
            }
            else -> {
                if (trying != null) return tryNext() // 外れの候補。覚えた接続先と登録はそのまま
                status = Status.UNVERIFIED
                search() // 別の場所で、同じ IP にほかの機器がいるのかもしれない
                handler.removeCallbacks(searchAgain)
                handler.postDelayed(searchAgain, searchPace.wait(SystemClock.elapsedRealtime()))
            }
        }
    }

    /** 確認に落ちたままのとき。Mac の IP が変わり、前の IP をほかの機器が使っていることもあるので、間を空けて確かめ直す */
    private fun checkAgain() {
        if (status != Status.UNVERIFIED || trying != null) return
        link.stop(Why.CHANGED) // 同じ接続先でも、もう一度試せるように
        review("確かめ直し")
    }

    /**
     * 解除のたびと、つながるたびにすぐ探し、そのあとは間を空けて探す（使っている間に Mac の IP が変わることがある）。
     * 接続先を知らない Wi-Fi では、見つからないことが続いたら、アプリの画面を開くまで探さない
     */
    private fun search() {
        val now = SystemClock.elapsedRealtime()
        if (!searchPace.isDue(now)) return
        val again = searchPace.again
        val known = nearby()
        if (known.isEmpty()) {
            if (again) return
            if (wifiNetwork != newPlace) searches = 0
            newPlace = wifiNetwork
            if (searches >= MAX_SEARCHES) return
            searches++
        }
        searchPace.began(now)
        seen.clear()
        candidates.clear()
        // 先頭は、もう失敗している。ほかの覚えた接続先は、最初だけ試す（2回目からは、名前で見つかったものだけ）
        seen.addAll(if (again) known.take(1) else known)
        if (!again) candidates.addAll(known.drop(1))
        AppLog.trace("Mac を名前で探す")
        finder.start(::found, ::searchFinished)
        if (trying == null) tryNext()
    }

    private fun found(place: InetSocketAddress) {
        if (!sameRange(place.address as Inet4Address) || !seen.add(place)) return
        candidates.add(place)
        if (trying == null) tryNext()
    }

    private fun searchFinished() {
        if (trying == null) notFound()
    }

    private fun notFound() {
        if (nearby().isEmpty()) AppLog.add(Event.NOT_FOUND) // 知っている場所なら「応答なし」を残してある
        review("探し終わり")
    }

    /** 次の候補を試す。なければ元の接続先に戻る */
    private fun tryNext() {
        val before = trying
        trying = candidates.removeFirstOrNull()
        if (trying != null) AppLog.trace("候補を試す") else if (before != null) AppLog.trace("候補は全部だめ")
        when {
            trying == before -> {}
            trying == null && !finder.searching -> notFound()
            else -> review("候補")
        }
    }

    private fun stopSearch() {
        finder.stop()
        candidates.clear()
        trying = null
    }

    /** 設定が変わったとき。今の接続は古い設定のものなので、切ってつなぎ直す */
    fun settingsChanged(why: Why) {
        stopSearch()
        searchPace.reset()
        searches = 0
        link.stop(why)
        status = Status.CONNECTING
        review("設定の変更")
    }

    /** スマホでコピーされた */
    private fun copied() {
        if (!settings.enabled) return
        pending = true
        when {
            !link.ready -> {
                AppLog.trace("コピーあり。つながったら送る")
                link.hurry()
            }
            reading || sending != 0 -> again = true // 前のコピーを扱い終えてから読む
            else -> sendPending()
        }
    }

    override fun onReady() {
        (trying ?: nearby().firstOrNull())?.let {
            if (settings.remember(it)) AppLog.add(Event.NEW_PLACE)
        }
        stopSearch()
        searchPace.reset() // つながったあとに接続先が変わったら、もう一度探せるように
        searches = 0
        AppLog.add(Event.CONNECTED, settings.macName.orEmpty())
        status = Status.CONNECTED
        sending = 0 // 前の接続で待っていた返事は、もう来ない
        if (pending) sendPending()
    }

    private fun sendPending() {
        if (reading) return
        reading = true
        reader.read { clip ->
            reading = false
            when (clip) {
                is Clip.Text -> send(clip)
                Clip.Secret -> giveUp(Why.SECRET)
                Clip.Other -> giveUp(Why.NOT_TEXT)
                Clip.Done -> finished(null)
                Clip.Empty -> { // コピーではない窓を合図と取り違えたとき。見せるログには残さない
                    AppLog.trace("クリップボードは空だった")
                    finished(null)
                }
                Clip.Failed -> giveUp(Why.UNREADABLE)
            }
        }
    }

    /** コピーを1つ扱い終えた。その間に次の合図が来ていれば、続けて読む */
    private fun finished(stamp: Long?) {
        stamp?.let(reader::markDone)
        pending = again
        again = false
        if (pending && link.ready) sendPending()
    }

    /** Mac のコピーが届いた。スマホのコピーのほうが新しければ入れない（同時なら Mac を優先） */
    override fun onCopy(copiedAt: Long, text: String, answer: (Int) -> Unit) {
        // 続けざまに入れると、Android の画面まわり（SystemUI）が落ちることがある。間を空けて入れる。
        // Mac は返事を待つ間のコピーを最後の1つにまとめるので、遅らせるだけでよい
        val wait = lastPut + PUT_INTERVAL - SystemClock.elapsedRealtime()
        if (wait > 0) handler.postDelayed({ if (ready) put(copiedAt, text, answer) }, wait) else put(copiedAt, text, answer)
    }

    private fun put(copiedAt: Long, text: String, answer: (Int) -> Unit) {
        if (!usable()) return // もうすぐ切れる。返事をしないので、次につないだときに改めて届く
        reader.read {
            val newest = reader.copiedAt
            val length = text.codePointCount(0, text.length)
            val result = when {
                newest != null && newest > copiedAt -> Secure.OLD
                reader.put(text, copiedAt) -> Secure.TAKEN
                else -> Secure.FAILED
            }
            lastPut = SystemClock.elapsedRealtime() // 書き終えたときから数える
            answer(result)
            when (result) {
                Secure.TAKEN -> {
                    AppLog.add(Event.RECEIVED, "$length")
                    onReceived?.invoke()
                }
                Secure.OLD -> AppLog.add(Event.NOT_TAKEN, Why.OLDER)
                else -> AppLog.add(Event.NOT_TAKEN, Why.NOT_WRITTEN)
            }
        }
    }

    private fun send(clip: Clip.Text) {
        val age = SystemClock.elapsedRealtime() - clip.copiedAt
        val rules = link.rules ?: return // 読む間に切れた。pending のままなので、次に送る
        val data = clip.text.toByteArray()
        when {
            rules.lifetime > 0 && age > rules.lifetime -> giveUp(Why.EXPIRED)
            data.size > rules.maxBytes -> giveUp(Why.TOO_LARGE)
            else -> {
                sendingStamp = clip.stamp
                sendingLength = clip.text.codePointCount(0, clip.text.length) // Mac の数え方に合わせる
                sending = link.sendCopy(data, clip.copiedAt) // 切れていたら 0。pending のままなので、次に送る
            }
        }
    }

    private fun giveUp(why: Why) {
        AppLog.add(Event.NOT_SENT, why)
        finished(reader.lastRead)
    }

    override fun onAnswer(copy: Int, result: Int) {
        if (copy != sending) return
        sending = 0
        when (result) {
            Secure.TAKEN -> AppLog.add(Event.SENT, "$sendingLength")
            Secure.OLD -> AppLog.add(Event.NOT_SENT, Why.OLDER)
            Secure.EXPIRED -> AppLog.add(Event.NOT_SENT, Why.EXPIRED)
            Secure.TOO_LARGE -> AppLog.add(Event.NOT_SENT, Why.TOO_LARGE)
            else -> AppLog.add(Event.NOT_SENT, Why.NOT_WRITTEN)
        }
        finished(sendingStamp)
    }

    /** 返事がないまま送り直し続けると、そのたびに見えない窓を前面に出すことになる。何回かであきらめる */
    override fun onNoAnswer(copy: Int) {
        if (copy == 0 || copy != sending || !patience.noAnswer(sendingStamp)) return
        sending = 0
        AppLog.add(Event.NOT_SENT, Why.NOT_REACHED)
        finished(sendingStamp)
    }

    private fun watchWifi(on: Boolean) {
        if (on == watchingWifi) return
        watchingWifi = on
        watchingSince = SystemClock.elapsedRealtime()
        if (on) {
            val request = NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI).build()
            network.registerNetworkCallback(request, wifiWatcher, handler)
        } else {
            network.unregisterNetworkCallback(wifiWatcher)
            wifi = null
            wifiNetwork = null
        }
    }

    /** 自分の Wi-Fi の IP が、Mac と同じ範囲か（SSID を見ないので位置情報の許可が要らない） */
    private fun sameRange(mac: Inet4Address) = wifi!!.linkAddresses.any { own ->
        val ip = own.address as? Inet4Address ?: return@any false
        val mask = if (own.prefixLength == 0) 0 else -1 shl (32 - own.prefixLength)
        toInt(ip) and mask == toInt(mac) and mask
    }

    private fun toInt(ip: Inet4Address) = ip.address.fold(0) { all, b -> (all shl 8) or (b.toInt() and 0xff) }

    override fun onUnbind(intent: Intent?): Boolean {
        shutDown()
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        shutDown()
        super.onDestroy()
    }

    private fun shutDown() {
        if (!ready) return
        ready = false
        current = null
        changed()
        handler.removeCallbacks(recheck)
        handler.removeCallbacks(searchAgain)
        unregisterReceiver(screen)
        reader.close()
        watchWifi(false)
        stopSearch()
        link.stop(Why.ACCESS_OFF)
        AppLog.add(Event.ACCESS_OFF)
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent) {
        // ロック画面の出入りでも似た合図が来る。画面オフやロック中にコピーすることはない
        if (ready && usable()) reader.onEvent(event)
    }

    override fun onInterrupt() {}

    private var last: Why? = null
    private var first = true

    /** 画面に出す状態。変わったら知らせる */
    var status = Status.CONNECTING
        private set(value) {
            if (field == value) return
            field = value
            changed()
        }

    /** CONNECTING は、つないでいる途中か、まだ決まっていない */
    enum class Status { CONNECTING, CONNECTED, NO_ANSWER, SEARCHING, AWAY, UNVERIFIED, UPDATE_MAC, UPDATE_PHONE }

    companion object {
        private const val FAILURES_BEFORE_SEARCH = 2
        private const val MAX_SEARCHES = 3 // 接続先を知らない Wi-Fi で探す回数
        private const val RECHECK_DELAY = 1_500L
        private const val WIFI_WAIT = 1_000L
        private val REFUSED = setOf(Status.UNVERIFIED, Status.UPDATE_MAC, Status.UPDATE_PHONE)
        private const val PUT_INTERVAL = 1_000L

        var current: LinkService? = null
            private set

        /** 登録・状態・ユーザー補助のどれかが変わったとき。メインスレッドで呼ぶ */
        var onChange: (() -> Unit)? = null

        private fun changed() {
            onChange?.invoke()
            ShareTile.refresh()
        }

        /** 共有のオン・オフを切り替える。アプリの画面とタイルの両方から呼ぶ */
        fun share(settings: Settings, on: Boolean) {
            settings.enabled = on
            AppLog.add(if (on) Event.SHARE_ON else Event.SHARE_OFF)
            current?.review("共有の切り替え")
            changed()
        }

        /** Mac のコピーがクリップボードに入った（画面を開いている間だけ） */
        var onReceived: (() -> Unit)? = null
    }
}
