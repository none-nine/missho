package io.github.none_nine.missho

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import java.net.Inet4Address
import java.net.InetSocketAddress

/**
 * 同じ Wi-Fi の中で、Mac が公開している名前を数秒だけ探す。start / stop は handler のスレッドだけで呼ぶ。
 *
 * 見つかったものが本物かは、ここではわからない。つないだときの証明書と鍵の確認で決める。
 */
class Finder(context: Context, private val handler: Handler) {
    private val nsd = context.getSystemService(NsdManager::class.java)
    private val wifi = context.applicationContext.getSystemService(WifiManager::class.java)
    private var search: Search? = null

    val searching get() = search != null

    /** 見つかるたびに found、時間が来たら finished を呼ぶ。stop したあとは、どちらも呼ばない */
    fun start(found: (InetSocketAddress) -> Unit, finished: () -> Unit) {
        stop()
        search = Search(found, finished).also { it.begin() }
    }

    fun stop() {
        search?.end()
        search = null
    }

    private inner class Search(val found: (InetSocketAddress) -> Unit, val finished: () -> Unit) :
        NsdManager.DiscoveryListener {
        private var services = 0
        private val waiting = ArrayDeque<NsdServiceInfo>()
        private var resolving: NsdManager.ResolveListener? = null // 古い Android は、同時に1つしか調べられない
        private var lock: WifiManager.MulticastLock? = null
        private val timeout = Runnable { finish() }

        fun begin() {
            if (Build.VERSION.SDK_INT < 33) { // 探すための知らせを、Wi-Fi の部品が捨てないようにする
                lock = wifi.createMulticastLock("missho").apply { setReferenceCounted(false); acquire() }
            }
            handler.postDelayed(timeout, SEARCH_TIME)
            nsd.discoverServices(TYPE, NsdManager.PROTOCOL_DNS_SD, this)
        }

        fun end() {
            handler.removeCallbacks(timeout)
            quietly { nsd.stopServiceDiscovery(this) }
            val old = resolving
            if (old != null && Build.VERSION.SDK_INT >= 34) quietly { nsd.stopServiceResolution(old) }
            lock?.release()
        }

        private fun finish() {
            if (search !== this) return
            stop()
            finished()
        }

        /**
         * Android は、前に見つけた古い答えを先に返すことがある。新しい答えに変わるのを待つため、
         * 探している間は、見つかったものを何度か聞き直す
         */
        private fun askAgain(info: NsdServiceInfo) {
            handler.postDelayed({
                if (search !== this) return@postDelayed
                waiting.add(info)
                resolveNext()
            }, ASK_AGAIN)
        }

        private fun resolveNext() {
            if (resolving != null) return
            val next = waiting.removeFirstOrNull() ?: return
            val listener = object : NsdManager.ResolveListener {
                override fun onServiceResolved(info: NsdServiceInfo) {
                    done(this, next, addresses(info))
                }

                override fun onResolveFailed(info: NsdServiceInfo, error: Int) {
                    done(this, next, emptyList())
                }
            }
            resolving = listener
            @Suppress("DEPRECATION") // 新しい方法は Android 14 から
            nsd.resolveService(next, listener)
        }

        private fun done(listener: NsdManager.ResolveListener, next: NsdServiceInfo, addresses: List<InetSocketAddress>) {
            handler.post {
                if (resolving === listener) resolving = null
                for (address in addresses) if (search === this) found(address)
                if (search === this) {
                    askAgain(next)
                    resolveNext()
                }
            }
        }

        override fun onServiceFound(info: NsdServiceInfo) {
            handler.post {
                if (search !== this || services >= MAX_SERVICES) return@post
                services++
                waiting.add(info)
                resolveNext()
            }
        }

        override fun onStartDiscoveryFailed(type: String, error: Int) {
            AppLog.trace("探せない（$error）")
            handler.post(::finish)
        }

        override fun onDiscoveryStarted(type: String) {}
        override fun onServiceLost(info: NsdServiceInfo) {}
        override fun onDiscoveryStopped(type: String) {}
        override fun onStopDiscoveryFailed(type: String, error: Int) {}
    }

    /** 名前と一緒に公開されている番号も使う（Mac でポート番号を変えても、登録し直さずに済む） */
    private fun addresses(info: NsdServiceInfo): List<InetSocketAddress> {
        if (info.port !in 1..65535) return emptyList()
        @Suppress("DEPRECATION")
        val all = if (Build.VERSION.SDK_INT >= 34) info.hostAddresses else listOfNotNull(info.host)
        return all.filterIsInstance<Inet4Address>().map { InetSocketAddress(it, info.port) }
    }

    /** もう終わっているものを止めると例外になる */
    private fun quietly(action: () -> Unit) = try { action() } catch (_: IllegalArgumentException) {}

    private companion object {
        const val TYPE = "_missho._tcp" // Mac 側の Beacon.swift と同じ
        const val SEARCH_TIME = 5_000L
        const val ASK_AGAIN = 1_000L
        const val MAX_SERVICES = 8 // 偽物が大量に公開しても、付き合わない
    }
}
