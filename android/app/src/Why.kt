package io.github.none_nine.missho

/**
 * つながらない・送らないなどの理由。文は言語ファイルにあり、text はログに添える短い文。
 * 名前はログのファイルに残るので、あとから変えない
 */
enum class Why(val text: Int) {
    // 切った・つながない理由
    SHARE_OFF(R.string.why_share_off),
    SCREEN_OFF(R.string.why_screen_off),
    LOCKED(R.string.why_locked),
    UNREGISTERED(R.string.why_unregistered),
    NO_WIFI(R.string.why_no_wifi),
    ELSEWHERE(R.string.why_elsewhere),
    LOST(R.string.why_lost),
    CHANGED(R.string.why_changed),
    ACCESS_OFF(R.string.why_access_off),

    // 送らない・入れない理由
    SECRET(R.string.why_secret),
    NOT_TEXT(R.string.why_not_text),
    UNREADABLE(R.string.why_unreadable),
    EXPIRED(R.string.why_expired),
    TOO_LARGE(R.string.why_too_large),
    OLDER(R.string.why_older),
    NOT_WRITTEN(R.string.why_not_written),

    // 確認や登録の失敗
    UPDATE_MAC(R.string.why_update_mac),
    UPDATE_PHONE(R.string.why_update_phone),
    OTHER_MAC(R.string.why_other_mac),
    BAD_KEY(R.string.why_bad_key),
    NOT_REGISTERED(R.string.why_not_registered),
    USED_QR(R.string.why_used_qr),
    CANNOT_SAVE(R.string.why_cannot_save),
    WRONG_QR(R.string.why_wrong_qr),
    NOT_REACHED(R.string.why_not_reached),
    KEY_STORE(R.string.why_key_store),

    // だれが解除したか
    BY_PHONE(R.string.why_by_phone),
    BY_MAC(R.string.why_by_mac),
}
