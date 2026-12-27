package io.github.none_nine.missho

import android.content.Context
import android.security.keystore.KeyProperties
import android.security.keystore.KeyProtection
import android.util.Base64
import java.net.InetSocketAddress
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.SecretKey
import javax.crypto.spec.SecretKeySpec

/** スマホに置く設定。有効時間などは Mac が持ち、つながるたびに伝えてくる */
class Settings(context: Context) {
    private val store = context.getSharedPreferences("settings", Context.MODE_PRIVATE)

    var enabled: Boolean
        get() = store.getBoolean("enabled", true)
        set(value) = store.edit().putBoolean("enabled", value).apply()

    /** 画面に出すログを残すか */
    var logging: Boolean
        get() = store.getBoolean("logging", true)
        set(value) = store.edit().putBoolean("logging", value).apply()

    /** 出さない巻物の受け取り方（Ninja.Scroll の file） */
    var scrollsOff: Set<String>
        get() = store.getStringSet("scrollsOff", emptySet())!!
        set(value) = store.edit().putStringSet("scrollsOff", value).apply()

    // ---- Mac の接続先。場所ごとに違うので、つながったものを新しい順に覚える ----

    fun places(): List<InetSocketAddress> = store.getString("places", "")!!.split(",").mapNotNull { text ->
        val ip = ipv4(text.substringBefore(":")) ?: return@mapNotNull null
        InetSocketAddress(ip, text.substringAfter(":").toIntOrNull() ?: return@mapNotNull null)
    }

    /** つながった接続先を先頭にする。同じ IP で番号が違うものは、古いので入れ替える。加わったら true */
    fun remember(place: InetSocketAddress): Boolean {
        val before = places()
        if (before.firstOrNull() == place) return false
        savePlaces(listOf(place) + before.filter { it.address != place.address })
        return place !in before
    }

    private fun savePlaces(places: List<InetSocketAddress>) = store.edit()
        .putString("places", places.take(MAX_PLACES).joinToString(",") { "${it.address.hostAddress}:${it.port}" }).apply()

    /**
     * このスマホの番号。最初に使うときに作る、でたらめな値（端末の情報ではない）。
     * Mac が、どの鍵で確かめるかを見分けるためのもの
     */
    fun phoneNumber(): ByteArray = bytes("phoneNumber") ?: ByteArray(16).also {
        SecureRandom().nextBytes(it)
        store.edit().putString("phoneNumber", text(it)).apply()
    }

    // ---- 登録した Mac ----

    /** 画面に出す Mac の名前。登録していなければ null */
    val macName: String? get() = store.getString("macName", null)

    /** Mac の証明書の SHA-256 */
    val macCert: ByteArray? get() = bytes("macCert")

    /** このスマホ専用の鍵。計算に使えるだけで、取り出せない。少し時間がかかるので、メインスレッドでは呼ばない */
    fun key(): SecretKey? = keys().getKey(KEY, null) as? SecretKey

    /** 鍵は、端末の鍵専用の保管庫（Android Keystore）に入れる */
    fun saveMac(mac: NewMac) {
        val same = macName != null && macCert.contentEquals(mac.cert) // 同じ Mac なら、ほかの場所の接続先も残す
        keys().setEntry(KEY, KeyStore.SecretKeyEntry(SecretKeySpec(mac.key, "HmacSHA256")),
            KeyProtection.Builder(KeyProperties.PURPOSE_SIGN).build())
        store.edit()
            .putString("macCert", text(mac.cert))
            .putString("macName", mac.name)
            .remove("key").remove("ttlMinutes").remove("macIp").remove("port") // 前の版のもの
            .commit()
        if (!same) savePlaces(emptyList())
        remember(mac.address)
    }

    /** Mac の側で外されたか、スマホで解除した */
    fun forgetMac() {
        store.edit().remove("macName").remove("macCert").remove("places").commit()
        try {
            keys().deleteEntry(KEY)
        } catch (_: Exception) { // 保管庫が使えないとき。Mac の証明書は消したので、残った鍵は使われない
        }
    }

    private fun keys() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    private fun bytes(name: String) = store.getString(name, null)?.let { Base64.decode(it, Base64.NO_WRAP) }
    private fun text(value: ByteArray) = Base64.encodeToString(value, Base64.NO_WRAP)

    private companion object {
        const val KEY = "mac"
        const val MAX_PLACES = 8
    }
}
