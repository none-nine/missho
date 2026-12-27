package io.github.none_nine.missho

import java.io.DataInputStream
import java.io.IOException
import java.net.Socket
import java.net.SocketTimeoutException
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import javax.crypto.Mac
import javax.crypto.SecretKey
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.X509TrustManager

/** つなぎ直しても直らない問題（登録や版の違い） */
class RefusedException(val why: Why) : IOException(why.name)

/**
 * TLS の接続と、相手の確認。形は mac/Sources/MisshoCore の Wire.swift・PhoneConnection.swift と同じ。
 * key は、ふだんは登録のときにもらった鍵、登録（purpose が REGISTER）では QR コードの合言葉。
 * pinned は Mac の証明書の SHA-256。QR コードで受け取ったもの。
 */
class Secure(raw: Socket, private val key: SecretKey, private val phoneNumber: ByteArray, private val pinned: ByteArray,
             private val purpose: Int = LINK) {
    private var mismatch = false

    /**
     * 自作の証明書なので、認証局ではなく自分で確かめる。
     * QR コードで受け取った指紋と違えば、ここで断る（こちらの計算値を見せる前に切れる）。
     */
    private val trust = object : X509TrustManager {
        override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) {
            val hash = MessageDigest.getInstance("SHA-256").digest(chain[0].encoded)
            if (!MessageDigest.isEqual(pinned, hash)) {
                mismatch = true
                throw CertificateException()
            }
        }

        override fun checkClientTrusted(chain: Array<X509Certificate>, authType: String) =
            throw CertificateException()

        override fun getAcceptedIssuers() = emptyArray<X509Certificate>()
    }

    private val socket: SSLSocket = SSLContext.getInstance("TLSv1.3").run {
        init(null, arrayOf(trust), null)
        socketFactory.createSocket(raw, raw.inetAddress.hostAddress, raw.port, true) as SSLSocket
    }.apply {
        enabledProtocols = arrayOf("TLSv1.3")
        soTimeout = raw.soTimeout // 重ねた側には引き継がれないことがある
    }

    private val input by lazy { DataInputStream(socket.inputStream) }

    /** 相手を確かめる。だめなら例外 */
    fun confirm() {
        try {
            socket.startHandshake()
        } catch (e: IOException) {
            if (mismatch) throw RefusedException(Why.OTHER_MAC)
            throw e
        }
        // 受け付けられる版の範囲（今は1つだけ）、用件、乱数、スマホの番号
        val hello = byteArrayOf(VERSION.toByte(), VERSION.toByte(), purpose.toByte()) +
            ByteArray(32).also { SecureRandom().nextBytes(it) } + phoneNumber
        send(HELLO, hello)
        val challenge = expect(CHALLENGE)
        if (challenge.size != 33 || challenge[0].toInt() != VERSION) throw IOException("あいさつの形が違う")
        send(PROOF, proof("phone", hello, challenge))
        if (!MessageDigest.isEqual(expect(PROOF), proof("mac", hello, challenge))) {
            throw RefusedException(Why.BAD_KEY)
        }
    }

    /** 決まった種類のものを受け取る。断られたら、その理由の例外にする */
    fun expect(kind: Int): ByteArray {
        val (got, payload) = receive(SMALL)
        if (got == REFUSED) throw refusal(payload)
        if (got != kind) throw IOException("順番が違う")
        return payload
    }

    private fun refusal(payload: ByteArray) = when (payload.firstOrNull()?.toInt()) {
        BAD_VERSION -> wrongVersion(payload.getOrNull(1)?.toInt() ?: 0)
        NOT_REGISTERED -> RefusedException(Why.NOT_REGISTERED)
        CLOSED -> RefusedException(Why.USED_QR)
        CANNOT_SAVE -> RefusedException(Why.CANNOT_SAVE)
        else -> RefusedException(Why.BAD_KEY)
    }

    private fun proof(role: String, hello: ByteArray, challenge: ByteArray): ByteArray =
        Mac.getInstance("HmacSHA256").run {
            init(key)
            update("$LABEL|$role|".toByteArray())
            update(pinned)
            update(hello)
            doFinal(challenge)
        }

    /** 生存確認とコピーが別々のスレッドから送るので、混ざらないようにする */
    @Synchronized
    fun send(kind: Int, payload: ByteArray = ByteArray(0)) {
        val size = payload.size
        val head = byteArrayOf((size shr 24).toByte(), (size shr 16).toByte(), (size shr 8).toByte(),
            size.toByte(), kind.toByte())
        socket.outputStream.write(head + payload)
    }

    private fun receive(limit: Int): Pair<Int, ByteArray> {
        val size = input.readInt()
        val kind = input.readUnsignedByte()
        if (size !in 0..limit) throw IOException("大きさが変")
        return kind to ByteArray(size).also { input.readFully(it) }
    }

    /**
     * 次のデータを待つ。wait ミリ秒のあいだ何も始まらなければ null。
     * 途中まで届いたものを時間切れで捨てないよう、待つのは最初の1バイトだけにする。
     */
    fun receiveOrNull(wait: Int, limit: Int): Pair<Int, ByteArray>? {
        socket.soTimeout = wait
        val first = try {
            input.readUnsignedByte()
        } catch (e: SocketTimeoutException) {
            return null
        }
        socket.soTimeout = PART_TIMEOUT
        val size = (first shl 24) or (input.readUnsignedByte() shl 16) or input.readUnsignedShort()
        val kind = input.readUnsignedByte()
        if (size !in 0..limit) throw IOException("大きさが変")
        return kind to ByteArray(size).also { input.readFully(it) }
    }

    companion object {
        const val HELLO = 1
        const val CHALLENGE = 2
        const val PROOF = 3
        const val REFUSED = 4
        const val PING = 5
        const val PONG = 6
        const val COPY = 7
        const val RECEIVED = 8
        const val REQUEST = 9
        const val NEW_KEY = 10
        const val PHONE_NAME = 11
        const val REGISTERED = 12
        const val RULES = 13

        // HELLO の用件
        const val LINK = 0
        const val REGISTER = 1

        // REFUSED の理由
        private const val BAD_VERSION = 1
        private const val NOT_REGISTERED = 2
        private const val CLOSED = 4
        private const val CANNOT_SAVE = 5

        // RECEIVED の結果
        const val TAKEN = 0
        const val OLD = 1
        const val FAILED = 2
        const val EXPIRED = 3
        const val TOO_LARGE = 4
        const val COPY_HEAD = 8 // 番号4 + 何ミリ秒前のコピーか4
        const val VERSION = 2 // つなぎ方の版
        const val KEY_SIZE = 32
        private const val SMALL = 256 // 鍵32 + Mac の名前200 が入る
        private const val PART_TIMEOUT = 10_000
        private const val LABEL = "missho-link-v2"

        /** 版が合わない。theirs は Mac の版 */
        fun wrongVersion(theirs: Int) = RefusedException(if (theirs > VERSION) Why.UPDATE_PHONE else Why.UPDATE_MAC)
    }
}
