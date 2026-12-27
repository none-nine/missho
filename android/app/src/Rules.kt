package io.github.none_nine.missho

import org.json.JSONException
import org.json.JSONObject

/** Mac から伝えられた設定。保存せず、切れたら捨てる */
data class Rules(val lifetime: Long = 120_000, val maxBytes: Int = MAX_BYTES) {
    /** 届いたものを当てはめる。知らない名前は読み飛ばし、範囲の外の値は受け付けずに前のままにする */
    fun with(message: ByteArray): Rules = try {
        val sent = JSONObject(String(message))
        Rules(
            sent.optLong("lifetime_ms", -1).takeIf { it in 0..MAX_LIFETIME } ?: lifetime,
            sent.optInt("max_bytes", -1).takeIf { it in 1..MAX_BYTES } ?: maxBytes,
        )
    } catch (_: JSONException) {
        this
    }

    companion object {
        const val MAX_BYTES = 1_000_000 // クリップボードに入るのは約1MB まで。Mac 側と同じ
        const val MAX_LIFETIME = 86_400_000L
    }
}
