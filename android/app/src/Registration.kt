package io.github.none_nine.missho

import android.net.Uri
import android.os.Build
import android.util.Base64
import java.io.IOException
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import javax.crypto.spec.SecretKeySpec

/** 数字4つの IP だけ。名前を渡すと名前解決の通信が起きるので、先に形を確かめる */
fun ipv4(text: String): Inet4Address? {
    val parts = text.split(".").map { it.toIntOrNull() ?: return null }
    if (parts.size != 4 || parts.any { it !in 0..255 }) return null
    return InetAddress.getByAddress(ByteArray(4) { parts[it].toByte() }) as? Inet4Address
}

/** 登録できた Mac。key は、このスマホ専用の鍵 */
class NewMac(val address: InetSocketAddress, val cert: ByteArray, val name: String, val key: ByteArray)

/**
 * QR コード（missho://pair?v=版&a=IP:番号,…&c=証明書の指紋&t=合言葉）での登録。
 * 合言葉は、記録にも設定にも残さないこと。
 */
class Registration private constructor(
    val addresses: List<InetSocketAddress>, private val cert: ByteArray, private val ticket: ByteArray,
) {
    /** 順に試して登録する。時間がかかるので、メインスレッドでは呼ばない。だめなら例外 */
    fun run(phoneNumber: ByteArray): NewMac {
        for (address in addresses) {
            val socket = Socket()
            try {
                try {
                    socket.connect(address, Link.CONNECT_TIMEOUT)
                } catch (_: IOException) {
                    continue // つながらなければ、次の接続先
                }
                socket.soTimeout = STEP_TIMEOUT
                return talk(Secure(socket, SecretKeySpec(ticket, "HmacSHA256"), phoneNumber, cert, Secure.REGISTER), address)
            } finally {
                try { socket.close() } catch (_: IOException) {}
            }
        }
        throw IOException("Mac につながらない")
    }

    private fun talk(secure: Secure, address: InetSocketAddress): NewMac {
        secure.confirm()
        val key = secure.expect(Secure.NEW_KEY)
        if (key.size <= Secure.KEY_SIZE) throw IOException("鍵の形が違う")
        val model = Build.MODEL.ifBlank { "Android" }.take(40)
        secure.send(Secure.PHONE_NAME, model.toByteArray())
        // Mac が一覧に加えてから、しまう。先にしまうと、Mac が加えられなかったときに前の登録まで失う
        secure.expect(Secure.REGISTERED)
        val name = String(key, Secure.KEY_SIZE, key.size - Secure.KEY_SIZE).filterNot(Char::isISOControl).take(40)
        return NewMac(address, cert, name.ifBlank { "Mac" }, key.copyOf(Secure.KEY_SIZE))
    }

    companion object {
        private const val STEP_TIMEOUT = 5_000

        /** リンクを読む。形が違えば RefusedException */
        fun read(link: Uri): Registration {
            val wrong = RefusedException(Why.WRONG_QR)
            if (link.scheme != "missho" || link.host != "pair") throw wrong
            val version = link.getQueryParameter("v")?.toIntOrNull() ?: throw wrong
            if (version != Secure.VERSION) throw Secure.wrongVersion(version)
            val addresses = link.getQueryParameter("a").orEmpty().split(",").map { text ->
                val ip = ipv4(text.substringBefore(":")) ?: throw wrong
                if (!ip.isSiteLocalAddress) throw wrong // 家の中の IP だけ。外の相手にはつながない
                val port = text.substringAfter(":").toIntOrNull()?.takeIf { it in 1..65535 } ?: throw wrong
                InetSocketAddress(ip, port)
            }.take(4)
            val cert = bytes(link, "c", 32) ?: throw wrong
            val ticket = bytes(link, "t", 16) ?: throw wrong
            return Registration(addresses, cert, ticket)
        }

        private fun bytes(link: Uri, name: String, size: Int) = try {
            Base64.decode(link.getQueryParameter(name).orEmpty(), Base64.URL_SAFE or Base64.NO_WRAP).takeIf { it.size == size }
        } catch (_: IllegalArgumentException) {
            null
        }
    }
}
